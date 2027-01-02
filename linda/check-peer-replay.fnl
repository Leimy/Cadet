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
(local upgrade (= (. arg 2) "--upgrade"))
(local live (or upgrade (= (. arg 2) "--live")))
(local automatic (or live (= (. arg 2) "--auto")))
(local host (assert (. arg 1) "supply a paired worker host"))
(h.private)

(fn interrupt [root space read]
  (var (proposal pid go) (values false nil nil))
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
                  ;; Reserve the back half of the peer's initial 32 in
                  ;; this fixture. All 16 remaining lanes must finish and
                  ;; seal before the first publication. No payload sniffing.
                  (read (fn [rpc]
                    (local rows (icollect [_ k (ipairs [71 117 112 158 153 97 92 138 133 174 77 72 118 113 154 98])]
                                  (.. k "," k ",local")))
                    (assert (= "stored 242" (string.match (rpc (.. "batch " space " take " (table.concat rows ";"))) "^[^;]+")))))
                  (set go assembly.index)
                  (c.send {:action :go}))
                (= input link) (carrier.put wire true (link:recv 2048))
                (let [packet (carrier.get wire true)
                      body (assert (carrier.verified c.token :request packet))
                      frame (and (not= body :hello) (carrier.accept assembly body))]
                  (when frame
                    (assert (= 7003 (string.unpack ">I2" frame 37)))
                    (assert (not (frame:find space 43 true)))
                    (assert (if (= 1 assembly.index) (= "CK2?" (frame:sub 43 46))
                                (= 0xd1 (frame:byte 43)))))
                  ;; First post-GO record is the take, second is the merge.
                  (if (and frame go (= assembly.index (+ go 2)))
                      (set proposal true)
                      (link:send packet))))))
        (s.send owner {:action :detach})
        (assert (= :detached (. (h.json (s.line owner)) :status))))))
  ;; First claim in the known fixture, after 16 local reservations.
  {: pid :key 136 :base 258})

(fn seed [state read path]
  (read (fn [rpc]
    (for [i 1 240]
      (assert (= (.. "stored " i)
                 (rpc (.. "commit " state.space " " (- i 1) " " (- i 1) " tuple-" i
                          " 0-0 seed-" i " srect_i" (- i 1))))))
    (assert (= "stored 241" (rpc (.. "commit " state.space " 240 240 image 0-0 layout mandelbrot_640_480_32_40_row_ocean62"))))))
  (interrupt path state.space read))
(fn displace [state rpc status job ?finish]
  (set job.cursor (+ 1 (. (status) :cursor)))
  (assert (= (.. "stored " job.cursor)
             (rpc (.. "batch " state.space " move " job.key "," job.base ",peer,local"))))
  (when ?finish
    (set job.winner (.. "batch " state.space " gather " job.key "," job.cursor ",local7,_KeZ"))
    (set job.cursor (+ job.cursor 1))
    (assert (= (.. "stored " job.cursor) (rpc job.winner)))))
(fn lose [root ?finish]
  (local lost
    (api.station root
      (fn [state _ read status path]
        (local job (seed state read path))
        (read (fn [rpc] (displace state rpc status job ?finish)))
        job) host))
  (set lost.child (assert (. (api.children root) :peer)))
  lost)
;; Use the real authenticated control channel and a disposable Station
;; with no identity grant. It must refuse the first handshake in EL0.
(fn unpaired [root]
  (api.station root
    (fn [state _ _ status path]
      (channel.connect host :paint
        (fn [fd c hello]
          (local (_ client) (h.addresses fd))
          (with-open [owner (h.socket (.. path "/control"))]
            (s.send owner {:action :attach : client :workerKey (s.hex c.token)})
            (assert (= (s.hex c.token) (. (h.json (s.line owner)) :token)))
            (c.send {:space state.space :volatile true})
            ;; On failure either endpoint can observe EOF first. Closing
            ;; the owner releases the route even if the worker already did.
            (assert (= :failed (. (c.receive 20000) :state))))
          (local now (status))
          (assert (and (= 0 now.clients) (= state.boot now.boot)
                       (= state.cursor now.cursor) (= (+ state.frames 1) now.frames)))
          (print "PASS valid host permit, unpaired guest refused before any Space request" hello.station))))))
(fn manual [root]
  (unpaired root)
  (local lost (lose root))
  (local first (api.remote host root))
  (assert (= :spark first.engine))
  (assert (and (= first.projection lost.child) (not= lost.pid first.pid)
               (= first.before lost.cursor) (= first.stored 15) (= first.duplicates 0)
               (= first.fenced 1) (> first.requests 0) (= first.rendered 0)))
  (local retry (api.remote host root))
  (assert (and (not= retry.pid first.pid) (= retry.stored retry.rendered 0)
               (= retry.duplicates first.stored) (= retry.fenced 1)
               (= first.after retry.before retry.after)))
  (assert (not (h.info (.. root "/projections"))))
  (print "PASS remote crash, new guests, UDP recovery, displaced ticket and stable retry"
         lost.child lost.pid first.pid retry.pid first.stored first.fenced first.before first.after retry.after))
;; Exercise the same background helper that the desktop starts. No
;; recovery command, host name or child ID goes to the helper.
(fn background [dir]
  (local a (.. dir "/m-first"))
  (local b (.. dir "/m-second"))
  (p.run ["mkdir" a b])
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
        (. (status) :cursor)) host))
  (assert (and (> head other.cursor) (= :pending (channel.publication pending))))
  (when (= (. arg 3) "--pause")
    (p.printf "Pending on both disks")
    (assert (io.read :l)))
  (when (= (. arg 3) "--app")
    ;; An unrelated, local-only test render gives the signed desktop a
    ;; temporary Images directory with two interrupted paired renders.
    (local output (p.run ["env" "-u" "CADET_TEST_PEER" (.. "CADET_IMAGE_DIR=" dir)
                          "build/mac/Cadet.app/Contents/MacOS/Cadet" "--farm-test"] 120))
    (assert (output:find "PASS Cadet desktop farm launcher") output)
    (assert (not (or (delivery.read a :peer.pending) (delivery.read b :peer.pending))) output)
    (print "PASS signed app reopened both pending images at launch"))
  (fn watcher [] (h.spawn ["build/policy/host-fnl" "linda/reconnect.fnl" dir]))
  (when (not= (. arg 3) "--app")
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
  (assert (= :spark first.engine second.engine))
  (assert (= first.fenced second.fenced 1))
  (assert (= first.rendered second.rendered first.charge second.charge 0))
  (assert (not (or (delivery.read a :peer.pending) (delivery.read b :peer.pending))))
  (assert (= :settled (channel.publication original) (channel.publication pending)))
  ;; Model loss of SETTLED after the worker recorded it. Restart the
  ;; helper with the old marker. Demand fresh guest receipts, even now.
  (delivery.enroll a host original.space original.projection)
  (with-open [watch (watcher)]
    (local line (s.line watch 4096 60000))
    (assert (string.find line (.. "Reconciled " lost.child) 1 true) line)
    (watch:send "scan\n")
    (assert (not (watch:ready 500)))
    (s.stop watch))
  (assert (not (delivery.read a :peer.pending)))
  (local repeated (delivery.read a :peer.receipt))
  (assert (and (= :spark repeated.engine) (not= repeated.pid first.pid)
               (= first.stored repeated.duplicates) (= 1 repeated.fenced)
               (= repeated.stored repeated.rendered repeated.charge 0)))
  (assert (= first.after (api.station a (fn [state] state.cursor))))
  ;; The local worker's exact result is still the winner after both
  ;; deliveries of the late remote tile. It consumes no new revision.
  (api.station b
    (fn [state _ read status]
      (assert (= head state.cursor))
      (read (fn [rpc] (assert (= (.. "duplicate " other.cursor) (rpc other.winner)))))
      (assert (= head (. (status) :cursor)))))
  (print "PASS background reconnect, busy image, lost publication and settlement replies, no new rendering"))
;; Keep both the parent and a local client alive across the outage.
(fn rolling [dir]
  (local root (.. dir "/m-active"))
  (p.run ["mkdir" root])
  (local rollout (when upgrade ((require :linda.roll) host)))
  (api.station root
    (fn [state _ read status path]
      (local job (seed state read path))
      (local pending (assert (delivery.read path :peer.pending)))
      (assert (= :pending (channel.publication pending)))
      (fn watcher [boot]
        (h.spawn ["build/policy/host-fnl" "linda/reconnect.fnl" path "--live" boot]))
      (with-open [wrong (watcher (.. state.boot "0"))]
        (assert (string.find (s.line wrong) "live parent unavailable" 1 true))
        (s.stop wrong))
      ;; Also refuse a replacement between the status poll and attach.
      (with-open [conn (h.socket (.. path "/control"))]
        (s.send conn {:action :attach :boot (.. state.boot "0")})
        (assert (= :replaced (. (h.json (s.line conn)) :status))))
      (local before (status))
      (p.printf "Parent %s boot %s PID %d revision %d, pending %s" state.space state.boot state.pid before.cursor pending.projection)
      (fn check [rpc]
        (assert (= (.. "duplicate " job.cursor) (rpc job.winner)) "local winner changed"))
      (fn settled [watch rpc]
        (local limit (+ (h.now) 120000000000))
        (var (done probes) (values false 0))
        (while (not done)
          (assert (< (h.now) limit) "live rejoin timed out")
          (check rpc)
          (set probes (+ probes 1))
          (when (watch:ready 150)
            (local line (s.line watch))
            (p.printf "%s" line)
            (set done (line:find (.. "Reconciled " pending.projection) 1 true))))
        (s.stop watch)
        (assert (not (delivery.read path :peer.pending)))
        (local after (status))
        (assert (and (= state.pid after.pid) (= state.boot after.boot) (= state.space after.space)))
        (p.printf "%d successful local probes during rejoin, same parent PID %d, revision %d" probes after.pid after.cursor)
        (assert (= :settled (channel.publication pending)))
        (delivery.read path :peer.receipt))
      (read (fn [rpc]
        (fn cycle []
          (when rollout (rollout.down))
          (displace state rpc status job true)
          (check rpc)
          (assert (= job.cursor (+ 2 before.cursor) (. (status) :cursor)))
          (p.printf "Local client reassigned and completed ticket %d at revision %d" job.key job.cursor)
          (with-open [watch (watcher state.boot)]
            (when rollout
              (local waiting (s.line watch))
              (p.printf "%s" waiting)
              (assert (and (waiting:find "^Waiting") (delivery.read path :peer.pending)))
              (rollout.up))
            (local first (settled watch rpc))
            (assert (and (= first.before job.cursor) (= first.after (+ 15 job.cursor))
                         (= first.stored 15) (= first.fenced 1) (= first.engine :spark)
                         (= first.duplicates first.charge first.rendered 0)))
            ;; Replay an old marker as if the last acknowledgement was lost.
            (delivery.enroll path host pending.space pending.projection)
            (with-open [again (watcher state.boot)]
              (local retry (settled again rpc))
              (assert (and (= retry.before retry.after first.after) (= retry.engine :spark)
                           (= retry.duplicates 15) (= retry.fenced 1)
                           (= retry.stored retry.charge retry.rendered 0))))
            (check rpc)
            (when rollout (rollout.verify))))
        (local (ok why) (xpcall cycle debug.traceback))
        (when (not ok)
          (when rollout (rollout.restore))
          (error why))))
      (print "PASS live parent, stale boot refused, SPARK replay, local winner retained, no repeat charge")) host))
(temp (if live rolling automatic background manual))
