(local host (require :host))
(local p (require :host.probe))
(local root (string.match (p.run ["pwd"]) "^(.-)\n"))
(local mode (. (p.options {:tcg true :hvf true} nil :hvf) :engine))
(fn temporary [test]
  (local dir (assert (string.match (p.run ["mktemp" "-d" "/private/tmp/keel-test.XXXXXXXX"]) "^(/private/tmp/keel%-test%.%w+)\n$")))
  (local (ok err) (xpcall test debug.traceback dir))
  (p.run ["rm" "-rf" "--" dir])
  (assert ok err))
(fn mkdir [path] (p.run ["mkdir" "-p" path]) path)
(fn missing [path]
  (local f (io.open path :rb))
  (when f (f:close) (error (.. "unexpected file " path))))
(fn flip [data offset]
  (.. (string.sub data 1 offset) (string.char (bxor (string.byte data (+ offset 1)) 1)) (string.sub data (+ 2 offset))))
(fn command [work script env ?dir]
  (local args ["env" "-C" (or ?dir root) (.. "CADET_ACCEL=" mode)])
  (each [k v (pairs env)] (table.insert args (.. k "=" v)))
  (p.extend args [(.. root "/build/spaces/cadet") work script]))
(fn repl [work script env ?timeout]
  (local out (p.run (command work script env) (or ?timeout 60)))
  (io.write out))
(fn crash [args check]
  (with-open [c (host.spawn args)]
    (assert (c:ready 20000) "no guest crash point")
    (var line "")
    (while (not (string.find line "\n"))
      (assert (< (length line) 100))
      (set line (.. line (c:read 1))))
    (local (pid marker) (string.match line "^kill%-guest%s+(%d+)%s*(%w*)\n$"))
    (assert pid line)
    (local snapshot (check marker))
    (c:crash (tonumber pid))
    ;; The control channel must survive the crash until the REPL observes it.
    (p.run ["sleep" "0.1"])
    (c:send "killed\n")
    (assert (= 0 (c:wait 25)))
    snapshot))
{: root : mode : temporary : mkdir : missing : flip : command : repl : crash}
