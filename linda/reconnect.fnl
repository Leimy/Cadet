;; The desktop wakes this helper at launch and after a render. When the
;; outbox is empty it sleeps on the app pipe with no timer or LAN traffic.
(local h (require :host))
(local p (require :host.probe))
(local delivery (require :linda.delivery))
(local api (require :linda.projections))
(local dir (assert (. arg 1) "supply the image directory"))
;; For an already running Station, bind to exactly one volume and boot.
;; Never mount a second copy if the owner exits or its socket goes away.
(local live (= "--live" (. arg 2)))
(local boot (when live (assert (and (string.match (. arg 3) "^b%x+$") (. arg 3)))))
(assert (or (= (length arg) 1) (and live (= (length arg) 3))))
(h.private)
(io.stdin:setvbuf :no)
(fn attach [root]
  (local (kind _ private) (h.info root))
  (assert (and (= kind :dir) private) "expected private image directory")
  (with-open [guard (h.lock (.. root "/delivery.lock"))]
    (local job (delivery.read root :peer.pending))
    (when job
      (assert (= :file (h.info (.. root "/shared.raw"))) "missing parent disk")
      ;; This is a mount hint. Even after a lost final acknowledgement,
      ;; only a fresh guest replay can complete an outstanding delivery.
      (local r (if live (api.live root job boot) (api.remote job.host root job)))
      (p.printf "Reconciled %s on %s, %d stored, %d duplicates, %d superseded, revision %d -> %d, %d rendered"
                job.projection job.host r.stored r.duplicates r.fenced r.before r.after r.rendered))))
(fn scan []
  (var waiting false)
  (fn attempt [root]
    (local (ok why) (pcall attach root))
    (when (not ok)
      (set waiting true)
      (p.printf "Waiting for %s (%s)" root (string.match (tostring why) "^[^\n]*"))))
  (if live (attempt dir)
      (= :dir (h.info dir))
      (let [files (p.run ["find" dir "-mindepth" "2" "-maxdepth" "2" "-name" "peer.pending" "-print0"])]
        (each [file (files:gmatch "([^%z]+)%z")]
          (local root (file:match "^(.+/m%-%w+)/peer%.pending$"))
          (when root (attempt root)))))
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
