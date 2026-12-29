;; Cut the render connection at the first committed proposal. The fault
;; lives here in a disposable client, never in the paired worker service.
(local api (require :linda.projections))
(local channel (require :linda.channel))
(local carrier (require :net.carrier))
(local h (require :host))
(local s (require :host.stream))
(local temp (require :host.temporary))
(local delivery (require :linda.delivery))
(local p (require :host.probe))
(local managed (= (. arg 2) "--service"))
(local automatic (or managed (= (. arg 2) "--auto")))
(local host (assert (. arg 1) "supply a paired worker host"))
(h.private)

(fn interrupt [root space]
  (var (proposal pid) (values nil nil))
  (channel.connect host :paint
    (fn [fd c hello]
      (set pid hello.pid)
      (with-open [owner (h.socket (.. root "/control"))
                  wire (h.tcp host channel.port)
                  link (h.udp "127.0.0.1")]
        ;; Forward the original authenticated paint frames unchanged until
        ;; the first merge. Withhold its final fragment and close the stream.
        (s.send owner {:action :attach :server "127.0.0.1" :client "127.0.0.1"
                       :port (link:port) :datagram true :workerKey (s.hex c.token)})
        (local route (h.json (s.line owner)))
        (link:connect "127.0.0.1" route.port)
        (assert (and (link:ready 3000) (= :open (carrier.verified c.token :reply (link:recv)))))
        (c.send {: space :track automatic})
        (local assembly (carrier.assembly))
        (while (not proposal)
          (local inputs (h.poll [wire link fd] 15000))
          (assert (> (length inputs) 0) "no committed merge from worker")
          (each [_ input (ipairs inputs)]
            (if (= input fd)
                (let [ready (c.receive 3000)]
                  (assert (= :ready ready.state))
                  (when automatic (delivery.enroll root host space ready.projection))
                  (c.send {:action :go}))
                (= input link) (carrier.put wire true (link:recv 2048))
                (let [packet (carrier.get wire true)
                      body (assert (carrier.verified c.token :request packet))
                      frame (and (not= body :hello) (carrier.accept assembly body))]
                  (if (and frame (= (frame:sub 80 85) "merge "))
                      (set proposal (frame:sub 80))
                      (link:send packet))))))
        (s.send owner {:action :detach})
        (assert (= :detached (. (h.json (s.line owner)) :status))))))
  (local (child key base) (proposal:match "^merge %x+ (%x+) peer %d+ %d+ %a+ (%d+),(%d+),peer"))
  (assert child proposal)
  {: pid : child : key : base})

(fn lose [root ?finish]
  (local lost
    (api.station root
      (fn [state _ read status path]
        (read (fn [rpc]
          (for [i 1 240]
            (assert (= (.. "stored " i)
                       (rpc (.. "commit " state.space " " (- i 1) " " (- i 1) " tuple-" i
                                " 0-0 seed-" i " srect_i" (- i 1))))))
          (assert (= "stored 241" (rpc (.. "commit " state.space " 240 240 image 0-0 layout mandelbrot_640_480_32_40_row_ocean62"))))))
        (local job (interrupt path state.space))
        (set job.cursor (+ 1 (. (status) :cursor)))
        (read (fn [rpc]
          (assert (= (.. "stored " job.cursor)
                     (rpc (.. "batch " state.space " move " job.key "," job.base ",peer,local"))))
          (when ?finish
            (set job.winner (.. "batch " state.space " gather " job.key "," job.cursor ",local7,_KeZ"))
            (set job.cursor (+ job.cursor 1))
            (assert (= (.. "stored " job.cursor) (rpc job.winner))))))
        job)))
  (assert (= lost.child (. (api.children root) :peer)))
  lost)
(fn manual [root]
  (local lost (lose root))
  (local first (api.remote host root))
  (assert (and (= first.projection lost.child) (not= lost.pid first.pid)
               (= first.before lost.cursor) (> first.stored 0) (= first.duplicates 0)
               (= first.fenced 1) (> first.requests 0) (= first.rendered 0)))
  (local retry (api.remote host root))
  (assert (and (not= retry.pid first.pid) (= retry.stored retry.rendered 0)
               (= retry.duplicates first.stored) (= retry.fenced 1)
               (= first.after retry.before retry.after)))
  (assert (not (h.info (.. root "/projections"))))
  (print "PASS remote crash, new guests, UDP recovery, displaced ticket and stable retry"
         lost.child lost.pid first.pid retry.pid first.stored first.fenced first.before first.after retry.after))
;; Both locks stand in for live renderers while we create the faults.
(fn prepare [a b]
  (local lost (lose a))
  (local other (lose b true))
  (local original (delivery.read a :peer.pending))
  (local pending (delivery.read b :peer.pending))
  (assert (= :pending (channel.publication original) (channel.publication pending)))
  ;; Crash after the second parent's commit but before CLOSED. The worker
  ;; must offer the same child again even though every row is now terminal.
  (local cut {})
  (local head
    (api.station b
      (fn [state _ _ status path]
        (fn disconnect [report]
          (assert (and (> report.stored 0) (= 1 report.fenced)))
          (error cut))
        (local (ok why) (pcall channel.replay path host state.space other.child pending disconnect))
        (assert (and (not ok) (= why cut)) why)
        (. (status) :cursor))))
  (assert (and (> head other.cursor) (= :pending (channel.publication pending))))
  (when (= (. arg 3) "--pause")
    (p.printf "Pending on both disks")
    (assert (io.read :l)))
  [lost other original pending head])
(fn drained [root]
  (local limit (+ (h.now) 100000000000))
  (while (delivery.read root :peer.pending)
    (assert (< (h.now) limit) "Station did not drain the image queue")
    (h.poll [] 100))
  ;; Wait until the parent VM has released its volume.
  (with-open [lock (h.lock (.. root "/delivery.lock") true)] true))
(fn background [dir a b]
  (local [lost other original pending head]
    (with-open [one (h.lock (.. a "/delivery.lock")) two (h.lock (.. b "/delivery.lock"))]
      (prepare a b)))
  (when managed (drained a) (drained b))
  (when (and (not managed) (= (. arg 3) "--app"))
    ;; An unrelated, local-only test render gives the signed desktop a
    ;; temporary Images directory with two interrupted paired renders.
    (local output (p.run ["env" "-u" "CADET_TEST_PEER" (.. "CADET_IMAGE_DIR=" dir)
                          "build/mac/Cadet.app/Contents/MacOS/Cadet" "--farm-test"] 120))
    (assert (output:find "PASS Cadet desktop farm launcher") output)
    (assert (not (or (delivery.read a :peer.pending) (delivery.read b :peer.pending))) output)
    (print "PASS signed app reopened both pending images at launch"))
  (fn watcher [] (h.spawn ["build/policy/host-fnl" "linda/reconnect.fnl" dir]))
  (when (and (not managed) (not= (. arg 3) "--app"))
    (with-open [watch (watcher)]
      (local limit (+ (h.now) 90000000000))
      ;; Temporarily keep one image busy. The other must still make progress.
      (with-open [lock (h.lock (.. a "/delivery.lock"))]
        (var ready false)
        (while (not ready)
          (assert (< (h.now) limit) "reconnect timed out")
          (local line (s.line watch 4096 60000))
          (print line)
          (set ready (string.find line (.. "Reconciled " other.child) 1 true)))
        (assert (delivery.read a :peer.pending)))
      (var done false)
      (while (not done)
        (assert (< (h.now) limit) "reconnect timed out")
        (local line (s.line watch 4096 60000))
        (print line)
        (set done (string.find line (.. "Reconciled " lost.child) 1 true)))
      (s.stop watch)))
  (local first (delivery.read a :peer.receipt))
  (local second (delivery.read b :peer.receipt))
  (assert (and (= first.projection lost.child) (not= lost.pid first.pid)
               (= first.before lost.cursor) (> first.stored 0) (= first.duplicates 0)
               (= first.after (+ first.before first.stored))))
  (assert (and (= second.projection other.child) (= second.duplicates (- head other.cursor))
               (= second.stored 0) (= second.before head second.after)))
  (assert (= first.fenced second.fenced 1))
  (assert (= first.rendered second.rendered first.charge second.charge 0))
  (assert (not (or (delivery.read a :peer.pending) (delivery.read b :peer.pending))))
  (assert (= :settled (channel.publication original) (channel.publication pending)))
  ;; Model loss of SETTLED after the worker recorded it. Restart the
  ;; helper with the old marker. No new guest or UDP merge is necessary.
  (delivery.enroll a host original.space original.projection)
  (if managed (drained a)
      (with-open [watch (watcher)]
        (local line (s.line watch 4096 15000))
        (assert (string.find line (.. "Confirmed " lost.child) 1 true) line)
        (watch:send "scan\n")
        (assert (not (watch:ready 500)))
        (s.stop watch)))
  (assert (not (delivery.read a :peer.pending)))
  (assert (= first.after (api.station a (fn [state] state.cursor))))
  ;; The local worker's exact result is still the winner after both
  ;; deliveries of the late remote tile. It consumes no new revision.
  (api.station b
    (fn [state _ read status]
      (assert (= head state.cursor))
      (read (fn [rpc] (assert (= (.. "duplicate " other.cursor) (rpc other.winner)))))
      (assert (= head (. (status) :cursor)))))
  (print (if managed "PASS Station services" "PASS background reconnect")
         "lost publication and settlement replies, superseded tickets, no new rendering"))
;; Use only fresh test directories in the installed service's normal
;; Images location. Never tell the service which host or IDs to use.
(fn image [dir use]
  (local path (assert (string.match (p.run ["mktemp" "-d" (.. dir "/m-XXXXXXXX")]) "^(.+)\n$")))
  (assert (= dir (path:match "^(.+)/m%-%w+$")))
  (local (ok err) (xpcall use debug.traceback path))
  (p.run ["rm" "-rf" "--" path])
  (assert ok err))
(fn exercise [dir]
  (p.run ["mkdir" "-p" dir])
  (image dir (fn [a] (image dir (fn [b] (background dir a b))))))
(if managed
    (do
      (local service ((require :linda.station-service) :reconcile))
      (assert (. (service.status) :loaded))
      (channel.connect host :status (fn [_ _ hello] (assert hello.managed)))
      (exercise (.. (os.getenv :HOME) "/Library/Application Support/Cadet/Images")))
    (temp (if automatic exercise manual)))
