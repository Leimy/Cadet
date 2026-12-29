;; Called once inside the SSH-staged, private extraction.
(local h (require :host))
(local p (require :host.probe))
(h.private)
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
  (print "Worker runtime staged. Start it explicitly in the foreground."))
