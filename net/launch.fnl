;; Runs inside a private temporary extraction on the receiver. Install only
;; when the old owner has released its exclusive lock.
(local host (require :host))
(local p (require :host.probe))
(local stream (require :host.stream))
(host.private)
(local root (or (. arg 3) (.. (os.getenv :HOME) "/.cadet-station")))
(assert (root:match "^/"))
(local runtime (.. root "/runtime"))
(fn private [path]
  (p.run ["mkdir" "-p" path])
  (local (kind _ owned) (host.info path))
  (assert (and (= kind :dir) owned) (.. "expected private directory " path)))
(private root)
(private runtime)
(local cpus (math.tointeger (. arg 1)))
(local accel (. arg 2))
(assert (and (<= 4 cpus 36) (or (= accel :tcg) (= accel :hvf))))
(fn report []
  (local state (host.json (p.run ["build/policy/host-fnl" "net/resident.fnl" :status "--root" root] 25 runtime)))
  (when (= state.status :running) (stream.output state) true))
(with-open [startup (host.lock (.. root "/launch.lock") true)]
  (local (ok lock) (pcall host.lock (.. root "/running.lock")))
  (if (not ok)
      (assert (report) "stop the previous Station before upgrading")
      (do
        (with-open [guard lock]
          (p.run ["ditto" "." runtime] 120))
        (p.run ["sh" "-ec" "nohup build/policy/host-fnl net/resident.fnl serve --root \"$3\" --cpus \"$1\" --accel \"$2\" </dev/null >>../station.log 2>&1 &"
                "start-station" (tostring cpus) accel root] 10 runtime)
        (var ready false)
        (for [i 1 150 &until ready]
          (host.poll [] 100)
          (when (= (host.info (.. root "/control")) :socket) (set ready (report))))
        (assert ready "Station did not report ready. Check ~/.cadet-station/station.log on the receiver."))))
