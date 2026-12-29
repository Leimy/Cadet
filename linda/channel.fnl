;; Paired Macs on a trusted LAN. Authenticate the exact bytes before JSON
;; decoding. Neither the long-lived pairing key nor the per-job carrier key
;; goes on the wire. Control metadata stays visible. Only the guests open paired Space records.
(local h (require :host))
(local s (require :host.stream))
(local r (require :host.report))
(local p (require :host.probe))
(local delivery (require :linda.delivery))
(local port 49741)
(fn path [host]
  (assert (and (host:match "^[%w][%w.%-]*$") (<= (length host) 200)) "supply a paired DNS name")
  (.. (os.getenv :HOME) "/.cadet-workers/" host ".key"))
(fn key [file]
  (local (kind n private) (h.info file))
  (assert (and (= kind :file) (= n 32) private)
          "No private worker pairing. From the checkout run ./fnl linda/workers.fnl install HOST first.")
  (p.read file))
(fn pin [host] (.. (path host) ".pub"))
(fn credentials [host]
  ;; A route chooses a configured peer by name, never by a network key.
  (.. (key (.. (os.getenv :HOME) "/.cadet-worker/runtime/identity")) (key (pin host))))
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
  ;; Separate from the authenticated stream. The worker guest verifies
  ;; this fixed transcript before accepting the policy executable.
  (fn permit [mode space child]
    (s.hex (h.hmac secret (.. session "/permit/" mode space (or child "")))))
  {: send : receive : permit :token (h.hmac secret (.. session "/ethernet"))})
(fn connect [host action use]
  (local secret (key (path host)))
  (with-open [fd (h.tcp host port)]
    (local c (channel fd secret false))
    (c.send (if (= :table (type action)) action {: action}))
    (local hello (c.receive 5000))
    (assert (and (= hello.state :available) (= hello.permitVersion 3))
            "update the paired Mac to Cadet Station.app and enroll both Station identities")
    (assert (= hello.station (s.hex (key (pin host)))) "unexpected Station public identity")
    (local operation (if (= (type action) :table) action.action action))
    (assert (or (and (= hello.cpus 34) (= hello.workers 32))
                (and (= hello.cpus 10) (= hello.workers 0)
                     (or (= operation :status) (= operation :merge))))
            "the paired Mac offers recovery only, rendering needs 34 virtual CPUs")
    (when (not= operation :status)
      (local send c.send)
      (set c.send (fn [job]
        (set c.send send)
        (local mode (if (= operation :sum) 0 (= operation :merge) 5 job.volatile 3 4))
        (set job.permit (c.permit mode job.space (when (= mode 5) job.projection)))
        (send job))))
    (use fd c hello)))
(fn publication [job]
  (var state nil)
  (connect job.host {:action :status :space job.space :projection job.projection}
    (fn [_ _ hello]
      (assert (= hello.rejoinVersion 2) "update the paired worker for automatic reconciliation")
      (set state hello.publication)))
  state)
(fn close-job [root c job result]
  (if job
      (do
        (delivery.record root job result)
        (c.send {:action :closed :space job.space :projection job.projection})
        (local ack (c.receive 5000))
        (assert (and (= :settled ack.state) (delivery.same job ack)))
        (delivery.retire root job))
      (c.send {:action :closed})))
(fn work [root host cfg run]
  (assert (and cfg.vz cfg.resident (= cfg.width 32) (= cfg.total 40) (not cfg.loss)))
  (connect host (if cfg.image :paint :sum)
    (fn [fd c hello]
      (local (_ client) (h.addresses fd))
      (p.printf "Direct worker Station %s, identity %s, ready guest %d" host hello.station hello.pid)
      (with-open [guard (h.lock (.. root "/delivery.lock"))
                  owner (h.socket (.. root "/control"))]
        (s.send owner {:action :attach : client :workerKey (s.hex c.token)})
        (local route (h.json (s.line owner)))
        (assert (= route.token (s.hex c.token)))
        (when cfg.track (assert (= 2 hello.rejoinVersion)))
        (var (job result) (values nil nil))
        (fn message []
          (local m (c.receive 90000))
          (when cfg.track
            (if (= m.state :ready) (set job (delivery.enroll root host cfg.space m.projection))
                (= m.state :done) (set result m)))
          m)
        (c.send {:space cfg.space :volatile cfg.volatile :track cfg.track})
        (run {: message
              :ready (fn [_ ms] (fd:ready ms))
              :send (fn [_ text] (c.send {:action (assert (text:match "^(%a+)\n$"))}))})
        (assert (= :retired (. (c.receive 15000) :state)))
        (s.send owner {:action :detach})
        (assert (= :detached (. (h.json (s.line owner)) :status)))
        (close-job root c job result)))))
;; Replay keeps the authenticated control stream, but all guest frames
;; travel as signed datagrams between the two observed IPv4 endpoints.
(fn replay [root host space projection ?job ?verify]
  (var result nil)
  (connect host :merge
    (fn [fd c hello]
      (assert (= 2 hello.mergeVersion) "stage the paired worker with SPARK replay support")
      (local (server client) (h.addresses fd))
      (with-open [owner (h.socket (.. root "/control"))]
        (s.send owner {:action :attach : client : server :port hello.port
                       :datagram true :workerKey (s.hex c.token)})
        (local route (h.json (s.line owner)))
        (assert (= route.token (s.hex c.token)))
        (fn transfer []
          (c.send {: space : projection :port route.port :track (and ?job true)})
          (local boot (c.receive 75000))
          (assert (not= boot.state :unreachable) "no UDP route between the paired Macs")
          (assert (not= boot.state :missing) "paired worker has no saved copy of this projection")
          (assert (and (= boot.state :ready) (= boot.projection projection)
                       (not= boot.pid hello.pid)) "worker could not reopen its projection")
          (c.send {:action :go})
          (local report (c.receive 75000))
          (assert (not= report.state :failed) "replay interrupted, retry the same parent and worker")
          (assert (and (= report.state :done) (= report.projection projection)
                       (= 0 report.charge report.tiles report.waves report.moves)
                       (= report.engine :spark) (= report.requests (+ report.batches 1 report.retried))) "invalid worker replay report")
          (assert (= :retired (. (c.receive 15000) :state)))
          (s.send owner {:action :sample})
          (local stats (h.json (s.line owner)))
          (assert (= (+ 1 report.requests) (. stats.tx 1) (. stats.rx 1)) "incomplete UDP replay")
          (set report.pid boot.pid)
          (set report.standby hello.pid)
          (set result report))
        (local (ok why) (pcall transfer))
        (s.send owner {:action :detach})
        (assert (= :detached (. (h.json (s.line owner)) :status)))
        (assert ok why)
        (when ?verify (?verify result))
        (close-job root c ?job result))))
  result)
{: path : pin : credentials : key : channel : connect : port : work : replay : publication}
