;; The owner console manages routes and reads receipts. Replies come from Keel.
(local host (require :host))
(local p (require :host.probe))
(local io-stream (require :host.stream))
(local c (require :net.carrier))
(local owner (require :net.owner))
(local volume (require :net.shared))
(local temporary (require :host.temporary))
(local {: line : send : output : words} io-stream)
(local names [:nic :ipv4 :udp :application])
(local limit 8)
(fn number [v] (assert (math.tointeger v)))
(fn count [xs] (accumulate [n 0 _ (pairs xs)] (+ 1 n)))
(fn station [stream control listener ?vz]
  (local ready (control :ready))
  (local [state id pid cpus] (words ready))
  (assert (= state :ready) "Station did not boot")
  (local boot (string.format "b%024x" (number id)))
  (local switch (c.switch))
  (local consoles {})
  (local links {})
  (var peak 0)
  (var running true)
  (fn status [action]
    (local row (words (control action)))
    (local [tag token received frames irq freq] row)
    (assert (and (= tag :report) (= id token) (= (length row) 10)) "wrong Station boot")
    (local hz (number freq))
    (local left (collect [i k (ipairs names)] k (/ (math.floor (+ 0.5 (/ (* (number (. row (+ 6 i))) 1e9) hz))) 1e6)))
    (var disk (words (control :volume)))
    (when (and (= 0 (length disk)) (= left.application 0))
      (set disk [:opening "0" "0" "0" "0" :pending]))
    (assert (= 6 (length disk)) "guest volume failed to open")
    (local [identity cursor reads writes flushes version] disk)
    (local book (icollect [_ v (ipairs (words (control :book)))] (number v)))
    (local [issued credit recoveries] book)
    (assert (and (= 23 (length book)) (<= credit issued)) "invalid guest ledger report")
    (local accounts {})
    (each [i k (ipairs names)]
      (local j (+ 4 (* (- i 1) 5)))
      (local (funded spent lost held attempt) (table.unpack book j (+ j 4)))
      (local available (- funded spent lost held))
      (assert (and (>= available 0) (> attempt 0)) "unbalanced account")
      (tset accounts k {:sponsor (if (= i 4) :service :interface) : funded : spent :forfeited lost : held : available : attempt}))
    {:status :running : boot :ledger {:source :guest :unit :ns : accounts}
     :bookkeeper {:issued_ticks issued :remaining_ticks credit :recovery_grants recoveries :frequency hz}
     :pid (number pid) :cpus (number cpus) :space identity :cursor (number cursor) :sqlite version
     :disk {:reads (number reads) :writes (number writes) :flushes (number flushes)}
     :clients (count links) :peak_clients peak :pending switch.pending :peak_pending switch.peak
     :late switch.late :received (number received) :frames (number frames) :irqs (number irq) :remaining_ms left})
  (fn close [conn]
    (local route (. consoles conn))
    (when route
      (c.detach switch route) (tset links route.link nil) (route.link:close))
    (tset consoles conn nil) (conn:close))
  (fn command [conn]
    (local route (. consoles conn))
    (local req (host.json (line conn 1024 3000)))
    (local action req.action)
    (if route
        (if (= action :detach) (send conn {:status :detached : boot})
            (do (assert (= action :sample))
                (send conn {:result (control :sample) :tx route.tx :rx route.rx
                            :pieces (icollect [i (pairs route.assembly.parts)] i)})
                true))
        ;; Check on the same control connection that owns the new route.
        ;; A replay may have polled a previous owner of this socket path.
        (and (= action :attach) req.boot (not= boot req.boot))
        (send conn {:status :replaced})
        (and (= action :attach) (< (count links) limit))
        (let [paired (and ?vz req.workerKey)
              framed (and paired (not req.datagram))
              link (if framed (host.tcp req.client (. (require :linda.channel) :port)) (host.udp req.server))]
          (when (not framed) (link:connect req.client (number req.port)))
          (local new (c.route link))
          ;; Only the private Unix owner may pair this route with the
          ;; authenticated worker session. No key is accepted over UDP.
          (when paired
            (set new.sealed true)
            (set new.framed framed)
            (assert (= 64 (length req.workerKey)))
            (set new.token (io-stream.unhex req.workerKey))
            ;; Initiate the UDP path from the desktop before the peer
            ;; retires its standby and opens the saved disk.
            (when (not framed)
              (c.put link false (c.signed new.token :reply :open))))
          (tset links link conn) (tset consoles conn new)
          (set peak (math.max peak (count links)))
          (send conn {:result ready : boot :port (link:port) :token (io-stream.hex new.token)})
          true)
        (or (= action :status) (= action :refuel) (= action :refuel-interface) (= action :refuel-service))
        (send conn (status action))
        (and (= action :stop) (not (next links)))
        (let [receipt (control :finish)]
          (assert (receipt:find "^closed\t"))
          (set running false)
          (send conn {:status :stopped : boot : receipt}))
        (send conn {:status :busy :clients (count links) : limit})))
  (output (status :status))
  (while running
    (local inputs [listener stream])
    (each [k (pairs links)] (table.insert inputs k))
    (each [k (pairs consoles)] (table.insert inputs k))
    (each [_ conn (ipairs (host.poll inputs)) &until (not running)]
      (if (= conn listener)
          (let [client (listener:accept)]
            (if (< (count consoles) 100) (tset consoles client false) (client:close)))
          (= conn stream)
          (let [size (string.unpack ">I4" (stream:read 4))]
            (assert (<= 60 size 1514))
            (local frame (stream:read size))
            (local (ok err) (pcall c.deliver switch frame))
            (when (and (not ok) (not (err:find "short child write"))) (error err)))
          (. links conn)
          (let [client (. links conn)
                (ok frame) (pcall (fn [] (c.admit switch (. consoles client) (c.get conn (. consoles client :framed)))))]
            (if (not ok) (close client)
                frame (do (stream:send (string.pack ">s4" frame))
                          (when ?vz (control :delivered)))))
          (not= nil (. consoles conn))
          (let [(ok keep) (pcall command conn)] (when (or (not ok) (not keep)) (close conn)))))))
(fn serve [root path cpus accel]
  (host.private)
  (p.run ["mkdir" "-p" root])
  (local (kind _ private) (host.info root))
  (assert (and private (= kind :dir)) "expected a private Station directory")
  (with-open [lock (host.lock (.. root "/running.lock"))]
    (local env {:CADET_RESIDENT "1" :CADET_STATION_VOLUME (volume root false) :CADET_STATION_BOOK (volume root true)
                :PATH (.. "bin:/opt/homebrew/bin:/usr/local/bin:" (os.getenv :PATH))})
    (temporary (fn [dir]
      ((if (= accel :vz) (require :mac.station) owner) dir {:role :server : accel : cpus :initial true :station true : env}
        (fn [wire control]
          (when (= :socket (host.info path)) (assert (os.remove path)))
          (with-open [listener (host.socket path true)]
            (local (ok err) (xpcall station debug.traceback wire control listener (= accel :vz)))
            (os.remove path) (assert ok err))))))))
(fn proxy [path action]
  (local (ok channel) (pcall host.socket path))
  (if (not ok) (output {:status :offline})
      (with-open [conn channel]
        (fn exchange [request]
          (send conn request)
          (local response (host.json (line conn)))
          (output response) response)
        (if (not= action :attach) (exchange {: action})
            (let [[client server] (io-stream.addresses)]
              (io.stdin:setvbuf :no)
              (output [client server])
              (local route (exchange {: action : client : server :port (number (io.read :l))}))
              (var attached route.token)
              (while attached
                (local ready (host.poll [conn 0] 120000))
                (local cmd (and (= 0 (. ready 1)) (io.read :l)))
                (if (or (= cmd :detach) (= cmd :sample)) (exchange {:action cmd}))
                (set attached (or (= cmd :alive) (= cmd :sample)))))))))
(local options {:root (.. (os.getenv :HOME) "/.cadet-station") :cpus "4" :accel :hvf})
(for [i 2 (length arg) 2]
  (local key (assert (string.match (. arg i) "^%-%-(%a+)$")))
  (assert (. options key)) (tset options key (assert (. arg (+ i 1)))))
(local action (assert (. arg 1)))
(local path (.. options.root "/control"))
(if (= action :serve)
    (do (assert (and (<= 4 (number options.cpus) 36) (or (= options.accel :tcg) (= options.accel :hvf) (= options.accel :vz))))
        (serve options.root path options.cpus options.accel))
    (proxy path action))
