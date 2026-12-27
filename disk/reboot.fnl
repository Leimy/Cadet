;; Only a block image crosses the reboot.
(local p (require :host.probe))
(local f (require :host.fixture))
(p.run ["./spaces/repl.sh" "--build"] 60)
(fn run [dir phase] (f.repl dir "disk/check.fnl" {:DISK_PHASE phase} 30))
(f.temporary
  (fn [tmp]
    (local original (.. tmp "/original"))
    (run original :create)
    (local four (p.read (.. original "/ack.raw")))
    (assert (= four (p.read (.. original "/programs.raw"))))
    (fn image [name bytes]
      (local dir (f.mkdir (.. tmp "/" name)))
      (p.write (.. dir "/programs.raw") bytes)
      dir)
    (local cold (image :new-collection four))
    (run cold :recover)
    (local five (p.read (.. cold "/programs.raw")))
    (assert (and (not= four five) (= 1048576 (length four) (length five))))
    (run cold :owner) (run cold :conflict)
    ;; Data flushed before the selector update.
    (run (image :fixture (.. (string.sub four 1 512) (string.sub five 513))) :incomplete)
    (each [_ offset (ipairs [0 24 8320])]
      (local bad (if (= offset 0) (.. (string.rep "\0" 512) (string.sub five 513)) (f.flip five offset)))
      (local dir (image (.. "damaged-" offset) bad))
      (run dir :damaged)
      (assert (= bad (p.read (.. dir "/programs.raw")))))))
