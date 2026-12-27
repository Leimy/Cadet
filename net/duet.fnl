;; SSH carries startup and observations. Only the virtual NIC carries guest data.
(local h (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(local owner (require :net.owner))
(local relay (require :net.relay))
(local temp (require :host.temporary))
(local opts ((require :net.options) {:message :value :drawterm :value :drop true :initial true :system true}))
(fn guest [link token config use]
  (temp (fn [dir]
    (owner dir config (fn [wire _ child]
      (local r (relay wire link token config))
      (use r (fn [cmd] (r.step child cmd))))))))
(fn server []
  (io.stdin:setvbuf :no)
  (local [client address] (s.addresses))
  (with-open [link (h.udp address)]
    (s.output [client address (link:port)])
    (local setup (h.json (assert (io.read :l))))
    (local [port key drop cpus initial extra] setup)
    (assert (and (<= 4 cpus 36) (or (= 5 (length setup)) (and (= 6 (length setup)) (= extra :station) initial (not drop)))))
    (link:connect client port)
    (guest link (s.unhex key) {:role :server : cpus :initial initial : drop :accel opts.accel :station extra}
      (fn [r step]
        (s.output (step :ready))
        (var running true)
        (while running
          (r.await 0)
          (local cmd (io.read :l))
          (when cmd (s.output (step cmd)))
          (set running (and cmd (not= cmd :finish))))))))
(fn compare [a b]
  (assert (= (length a) (length b)))
  (each [i row (ipairs a)] (p.same row (. b i))))
(fn exercise [client server ?display]
  (fn step [side cmd expected]
    (local event ((if (= side :client) client server) cmd))
    (local fields (icollect [v (event.result:gmatch "[^\t]+")] v))
    (print side event.result)
    (assert (= (. fields 1) expected) "unexpected guest response")
    (when ?display (?display side fields))
    event)
  (local a (step :client :ready :ready))
  (local b (step :server :ready :ready))
  (assert (not= (. (s.words a.result) 2) (. (s.words b.result) 2)))
  (when opts.system (step :server :limit :limited))
  (step :client :send :sent)
  (when opts.system (step :client :waiting :pending) (step :server :recover :recovered))
  (step :server :stalled :exhausted)
  (step :client :waiting :pending)
  (when (not opts.initial) (step :client :clerk :clerk) (step :server :clerk :clerk))
  (local x (step :client :quiet :quiet))
  (local y (step :server :quiet :quiet))
  (assert (and (= 1 (length x.tx)) (= 0 (length x.rx) (length y.tx))) "expected one request and no reply")
  (compare x.tx y.rx)
  (when opts.pause
    (print "Receiver suspended. Press Return to fund its application and collect the reply.")
    (assert (io.read :l))
    (step :client :waiting :pending))
  (step :server :renew :refueled)
  (step :client :collect :collected)
  (step :client :echo :sent)
  (step :client :collect-echo :collected)
  (when opts.drop (step :client :drop :sent) (step :server :discarded :discarded) (step :client :unanswered :pending))
  (each [_ side (ipairs [:client :server])] (step side :quiet :quiet))
  (local left (step :client :finish :closed))
  (local right (step :server :finish :closed))
  (compare left.tx right.rx) (compare left.rx right.tx)
  (assert (and (= (length left.tx) (if opts.drop 3 2)) (= (length left.rx) 2)) "missing or duplicated frame")
  (each [i answer (ipairs left.rx)]
    (local [src dst n crc] (. left.tx i))
    (p.printf "UDP %d -> %d, %d bytes, frame CRCs %08x / %08x" src dst n crc (. answer 4)))
  (when opts.drop (print "PASS third request dropped before guest RX, sender still pending"))
  (when opts.system (print "PASS receiver refueled from recovery reserve before the period boundary"))
  (print (if opts.initial "PASS two initial-actor guests, two replies, idle grants unchanged, no retransmission"
             "PASS two guests, two replies, no retransmission or periodic idle alarm")))
(fn run [?display]
  (local bundle (require :net.bundle))
  (with-open [remote (bundle.deploy opts)]
    (local [src dst port] (h.json (s.line remote)))
    (with-open [link (h.udp src)]
      (link:connect dst port)
      (local key (h.key))
      (s.send remote [(link:port) (s.hex key) (or opts.drop false) opts.peer-cpus (or opts.initial false)])
      (local config {:role :client :cpus opts.cpus :accel opts.accel :initial opts.initial :message opts.message})
      (guest link key config
        (fn [r client]
          (fn other [cmd]
            (when (not= cmd :ready) (remote:send (.. cmd "\n")))
            (r.await remote 20000)
            (h.json (s.line remote)))
          (exercise client other ?display))))
    (s.stop remote)))
(io.stdout:setvbuf :no)
(if opts.server (server)
    (do
      (set opts.message (or opts.message "Hello from Keel!"))
      (assert (and (<= (length opts.message) 1200) (not (opts.message:find "[^ -~]"))) "supply up to 1200 printable ASCII characters")
      (assert (not (and opts.initial (or opts.system opts.drawterm))) "--system and the viewer require the clerk guest")
      (p.run ["./spaces/repl.sh" "--build"] 120)
      (if opts.drawterm ((. (require :net.screen) :monitor) opts.drawterm run) (run))))
