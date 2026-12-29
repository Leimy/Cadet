;; The desktop wakes this helper at launch and after a render. When the
;; outbox is empty it sleeps on the app pipe with no timer or LAN traffic.
(local h (require :host))
(local p (require :host.probe))
(local delivery (require :linda.delivery))
(local channel (require :linda.channel))
(local api (require :linda.projections))
(local dir (assert (. arg 1) "supply the image directory"))
(h.private)
(io.stdin:setvbuf :no)
(fn reconcile [root]
  (local (kind _ private) (h.info root))
  (assert (and (= kind :dir) private) "expected private image directory")
  (with-open [guard (h.lock (.. root "/delivery.lock"))]
    (local job (delivery.read root :peer.pending))
    (when job
      (assert (= :file (h.info (.. root "/shared.raw"))) "missing parent disk")
      ;; Check reachability and the worker's durable offer before booting.
      (local state (channel.publication job))
      (if (= state :settled)
          (do (delivery.retire root job)
              (p.printf "Confirmed %s on %s" job.projection job.host))
          (= state :pending)
          (let [r (api.remote job.host root job)]
            (p.printf "Reconciled %s on %s, %d stored, %d duplicates, %d superseded, revision %d -> %d, %d rendered"
                      job.projection job.host r.stored r.duplicates r.fenced r.before r.after r.rendered))
          (error "worker has no matching publication")))))
(fn scan []
  (var waiting false)
  (when (= :dir (h.info dir))
    (local files (p.run ["find" dir "-mindepth" "2" "-maxdepth" "2" "-name" "peer.pending" "-print0"]))
    (each [file (files:gmatch "([^%z]+)%z")]
      (local root (file:match "^(.+/m%-%w+)/peer%.pending$"))
      (when root
        (local (ok why) (pcall reconcile root))
        (when (not ok)
          (set waiting true)
          (p.printf "Waiting for %s (%s)" root (string.match (tostring why) "^[^\n]*"))))))
  waiting)
(var delay 1000)
(var active true)
(while active
  (local (ok waiting) (pcall scan))
  (when (not ok) (p.printf "Image scan failed %s" waiting))
  (local events (h.poll [0] (if (or (not ok) waiting) delay -1)))
  (if (. events 1)
      (do (set active (= :scan (io.read :l))) (set delay 1000))
      (set delay (math.min 30000 (* delay 2)))))
