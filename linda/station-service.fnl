;; Per-login services for the two ends of a paired image publication.
;; Only the manager needs launchctl. Jobs and recovery use the paired link.
(local h (require :host))
(local p (require :host.probe))
(local report (require :host.report))
(local home (assert (os.getenv :HOME)))
(local base (.. home "/Library/Application Support/Cadet"))
(local agents (.. home "/Library/LaunchAgents"))
(fn private [dir]
  (p.run ["mkdir" "-p" dir])
  (local (kind _ own) (h.info dir))
  (assert (and own (= kind :dir)) (.. "expected a private directory " dir)))
(fn service [role]
  (assert (or (= role :worker) (= role :reconcile)))
  (local worker (= role :worker))
  (local root (if worker (.. home "/.cadet-worker") (.. base "/Station")))
  (local runtime (.. root "/runtime"))
  (local label (.. "org.cadet.station." role))
  (local plist (.. agents "/" label ".plist"))
  (local domain (.. "gui/" (assert (string.match (p.run ["id" "-u"]) "^%d+"))))
  (local target (.. domain "/" label))
  (local queue (.. root "/Queue"))
  (local log (.. root "/" role ".log"))
  (fn loaded []
    (local (_ _ rc) (h.run ["launchctl" "print" target] 10))
    (= 0 rc))
  (fn status [] {: label :installed (= :file (h.info plist)) :loaded (loaded) : log})
  (fn stop []
    ;; Give the worker an opportunity to finish its current job. The
    ;; running lock also covers an earlier standalone worker installation.
    (when (and worker (h.info root))
      (p.write (.. root "/stop") "")
      (var idle false)
      (for [i 1 300 &until idle]
        (local (ok lock) (pcall h.lock (.. root "/running.lock")))
        (if ok (do (lock:close) (set idle true)) (h.poll [] 100)))
      (assert idle "worker still draining, retry after the job completes"))
    (when (loaded) (p.run ["launchctl" "bootout" target] 30))
    (when worker (os.remove (.. root "/stop"))))
  (fn start []
    (assert (= :file (h.info plist)) "install the Station service first")
    (when (not (loaded))
      (when worker (os.remove (.. root "/stop")))
      (p.run ["launchctl" "bootstrap" domain plist] 30))
    (when worker
      (for [i 1 200 &until (h.info (.. root "/ready"))] (h.poll [] 100))
      (assert (h.info (.. root "/ready")) (.. "worker failed to start, see " log))))
  (fn install [stage ?address]
    (private root)
    (private runtime)
    (when (not worker) (private queue))
    (p.run ["mkdir" "-p" agents])
    (local args [(.. runtime "/build/policy/host-fnl")])
    (p.extend args (if worker ["linda/work-station.fnl" (assert ?address) "--service"]
                       ["linda/reconnect.fnl" (.. base "/Images") "--service"]))
    (local spec {:Label label :ProgramArguments args :WorkingDirectory runtime
                 :RunAtLoad true :KeepAlive {:SuccessfulExit false} :ThrottleInterval 3
                 :StandardOutPath log :StandardErrorPath log
                 :EnvironmentVariables {:HOME home :PATH "/usr/bin:/bin:/usr/sbin:/sbin"}})
    (when (not worker) (set spec.QueueDirectories [queue]))
    (local xml (p.run ["plutil" "-convert" "xml1" "-o" "-" "-"] 10 nil (report.json spec)))
    (with-open [lock (h.lock (.. root "/install.lock"))]
      (stop)
      (when worker (os.remove (.. root "/ready")))
      (stage runtime)
      (local temp (.. root "/agent.new"))
      (p.write temp xml)
      (h.sync temp)
      (assert (os.rename temp plist))
      (start)))
  (fn uninstall []
    (stop)
    ;; Keep the private volumes, delivery records and pairing.
    (when (h.info plist) (assert (os.remove plist))))
  {: install : stop : start : status : uninstall : root : runtime})
service
