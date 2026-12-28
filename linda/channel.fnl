;; Paired Macs on a trusted LAN. Authenticate the exact bytes before JSON
;; decoding. Neither the long-lived pairing key nor the per-job carrier key
;; goes on the wire. Payloads are visible, just like the Ethernet carrier.
(local h (require :host))
(local s (require :host.stream))
(local r (require :host.report))
(local p (require :host.probe))
(local port 49741)
(fn path [host]
  (assert (and (host:match "^[%w][%w.%-]*$") (<= (length host) 200)) "supply a paired DNS name")
  (.. (os.getenv :HOME) "/.cadet-workers/" host ".key"))
(fn key [file]
  (local (kind n private) (h.info file))
  (assert (and (= kind :file) (= n 32) private)
          "No private worker pairing. From the checkout run ./fnl linda/workers.fnl install HOST first.")
  (p.read file))
(fn nonce [fd]
  (local text (s.line fd 33 5000))
  (assert (and (= 32 (length text)) (text:match "^%x+$")) "invalid Station challenge")
  text)
(fn channel [fd secret server]
  (local fresh (s.hex (h.key)))
  (fd:send (.. fresh "\n"))
  (local other (nonce fd))
  (local session (.. "cadet/worker/1/" (if server (.. fresh other) (.. other fresh))))
  (local write (if server :worker :desktop))
  (local read (if server :desktop :worker))
  (var (tx rx) (values 0 0))
  (fn send [obj]
    (local body (r.json obj))
    (set tx (+ tx 1))
    (local tag (h.hmac secret (.. session write tx "/" body)))
    (fd:send (.. (s.hex tag) body "\n")))
  (fn receive [timeout]
    (local raw (s.line fd (if server 512 16384) timeout))
    (local body (raw:sub 65))
    (set rx (+ rx 1))
    (assert (h.hmac secret (.. session read rx "/" body) (s.unhex (raw:sub 1 64)))
            "wrong Station pairing or out-of-order message")
    (h.json body))
  {: send : receive :token (h.hmac secret (.. session "/ethernet"))})
(fn connect [host action use]
  (local secret (key (path host)))
  (with-open [fd (h.tcp host port)]
    (local c (channel fd secret false))
    (c.send {: action})
    (local hello (c.receive 5000))
    (assert (and (= hello.state :available) (= hello.cpus 34) (= hello.workers 32)))
    (use fd c hello)))
(fn work [root host cfg run]
  (assert (and cfg.vz cfg.resident (= cfg.width 32) (= cfg.total 40) (not cfg.loss)))
  (connect host (if cfg.image :paint :sum)
    (fn [fd c hello]
      (local (_ client) (h.addresses fd))
      (p.printf "Direct worker Station %s, session %s, ready guest %d" host hello.station hello.pid)
      (with-open [owner (h.socket (.. root "/control"))]
        (s.send owner {:action :attach : client :workerKey (s.hex c.token)})
        (local route (h.json (s.line owner)))
        (assert (= route.token (s.hex c.token)))
        (c.send {:space cfg.space :volatile cfg.volatile})
        (run {:message (fn [] (c.receive 90000))
              :ready (fn [_ ms] (fd:ready ms))
              :send (fn [_ text] (c.send {:action (assert (text:match "^(%a+)\n$"))}))})
        (assert (= :retired (. (c.receive 15000) :state)))
        (s.send owner {:action :detach})
        (assert (= :detached (. (h.json (s.line owner)) :status)))
        (c.send {:action :closed})))))
{: path : key : channel : connect : port : work}
