;; Serialize first builds. Only publish a complete, verified toolchain.
(local h (require :host))
(local p (require :host.probe))
(h.private)
(local cache (assert (os.getenv :KEEL_TOOLS)))
(local parent (assert (cache:match "^(/.+)/[^/]+$") "expected absolute compiler cache path"))
(p.run ["mkdir" "-p" parent])
(fn install [dir]
  (local seed (os.getenv :CADET_COMPILER_SEED))
  (local name "gnat-aarch64-elf-darwin-aarch64-16.1.0-1")
  (when seed
    (each [_ item (ipairs [(.. name ".tar.gz") "system.ads"])]
      (p.run ["cp" (.. seed "/" item) dir])))
  (p.run ["env" (.. "KEEL_TOOLS=" dir) "./tools.sh" "--compiler"] 900)
  (p.run [(.. dir "/" name "/bin/aarch64-elf-gcc") "--version"])
  (p.run ["mkdir" "-p" "rts/adalib" "rts/adainclude"] 10 dir)
  (assert (os.rename (.. dir "/system.ads") (.. dir "/rts/adainclude/system.ads")))
  (assert (os.remove (.. dir "/" name ".tar.gz")))
  (p.write (.. dir "/ready") "")
  (assert (os.rename dir cache)))
(with-open [lock (h.lock (.. parent "/install.lock") true)]
  (when (not= (h.info (.. cache "/ready")) :file)
    (local dir (assert (string.match (p.run ["mktemp" "-d" (.. parent "/compiler.XXXXXXXX")]) "^(.+)\n$")))
    (local (ok err) (pcall install dir))
    (when (not ok)
      (p.run ["rm" "-rf" "--" dir])
      (error (.. "GNAT setup failed. Retry with ./cadet --compiler.\n" err)))))
(print "GNAT ready in" cache)
