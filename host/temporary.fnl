(local p (require :host.probe))
(fn temporary [test]
  (local dir (assert (string.match (p.run ["mktemp" "-d" "/private/tmp/keel-test.XXXXXXXX"]) "^(/private/tmp/keel%-test%.%w+)\n$")))
  (local (ok err) (xpcall test debug.traceback dir))
  (p.run ["rm" "-rf" "--" dir])
  (assert ok err))
temporary
