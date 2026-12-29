;; Called once inside the SSH-staged, private extraction.
(local h (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(h.private)
(when (. arg 1)
  (local service ((require :linda.station-service) :worker))
  (local action (. arg 1))
  (if (= :install action)
      (let [[_ _ ip] (s.words (assert (os.getenv :SSH_CONNECTION)))]
        (service.install (fn [runtime] (p.run ["ditto" "." runtime] 90)) ip))
      (or (= action :stop) (= action :start) (= action :uninstall))
      ((. service action))
      (error "unknown worker service action"))
  (s.output (service.status))
  (os.exit 0))
(local [_ _ address] (s.words (assert (os.getenv :SSH_CONNECTION))))
(local root (.. (os.getenv :HOME) "/.cadet-worker"))
(local runtime (.. root "/runtime"))
(p.run ["mkdir" "-p" runtime])
(each [_ path (ipairs [root runtime])]
  (local (kind _ private) (h.info path))
  (assert (and private (= kind :dir)) "expected private worker directory"))
(with-open [install (h.lock (.. root "/install.lock"))]
  (with-open [guard (h.lock (.. root "/running.lock"))]
    (os.remove (.. root "/ready"))
    (os.remove (.. root "/stop"))
    (p.run ["ditto" "." runtime] 90))
  (p.run ["sh" "-ec" "nohup build/policy/host-fnl linda/work-station.fnl \"$1\" </dev/null >>../worker.log 2>&1 &"
          "start-workers" address] 10 runtime)
  (for [i 1 150 &until (h.info (.. root "/ready"))] (h.poll [] 100))
  (assert (h.info (.. root "/ready")) "worker failed to boot, see ~/.cadet-worker/worker.log")
  (print "Worker Station ready"))
