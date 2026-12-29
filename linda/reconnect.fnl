;; launchd owns the service. A standalone desktop can also use the
;; same scan loop while connected to a private wake pipe.
(local h (require :host))
(local p (require :host.probe))
(local delivery (require :linda.delivery))
(local channel (require :linda.channel))
(local api (require :linda.projections))
(local dir (assert (. arg 1) "supply the image directory"))
(local service (= (. arg 2) "--service"))
(h.private)
(when (not service) (io.stdin:setvbuf :no))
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
(var previous {})
(fn scan []
  (local problems {})
  (var waiting false)
  (when (= :dir (h.info dir))
    (local files (p.run ["find" dir "-mindepth" "2" "-maxdepth" "2" "-name" "peer.pending" "-print0"]))
    (each [file (files:gmatch "([^%z]+)%z")]
      (local root (file:match "^(.+/m%-%w+)/peer%.pending$"))
      (when root
        (local (ok why) (pcall reconcile root))
        (when (not ok)
          (set waiting true)
          (local problem (string.match (tostring why) "^[^\n]*"))
          (tset problems root problem)
          (when (not= problem (. previous root))
            (p.printf "Waiting for %s (%s)" root problem))))))
  (set previous problems)
  waiting)
(fn drain []
  ;; Consume the wakeup BEFORE scanning. An enrollment racing this
  ;; scan leaves a new wakeup for launchd even if this process exits.
  (local wake "../Queue/scan")
  (when (and service (h.info wake)) (assert (os.remove wake)))
  (scan))
(var delay 1000)
(var active true)
(while active
  (local (ok waiting) (pcall drain))
  (when (not ok) (p.printf "Image scan failed %s" waiting))
  (local retry (or (not ok) waiting))
  (if service
      (if retry (h.poll [] delay) (set active false))
      (. (h.poll [0] (if retry delay -1)) 1)
      (do (set active (= :scan (io.read :l))) (set delay 500)))
  (set delay (math.min 30000 (* delay 2))))
