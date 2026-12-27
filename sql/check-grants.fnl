(local p (require :host.probe))
(local f (require :host.fixture))
(p.run ["./spaces/repl.sh" "--build"] 60)
(p.run ["./net/stack-build.sh" "--grant-barrier"] 180)
(f.temporary
  (fn [tmp]
    ;; Only this temporary checkout sees the test issuer.
    (local fault (.. tmp "/fault"))
    (f.mkdir (.. fault "/build/sql"))
    (each [_ name (ipairs [:spaces :disk :sql "build/disk" "build/storage" "build/policy"
                           "build/sql/start.elf" "build/sql/engine.elf" "build/sql/board.img"])]
      (p.run ["ln" "-s" (.. f.root "/" (if (= name "build/sql/board.img") "build/sql/barrier.img" name))
              (.. fault "/" name)]))
    (fn boot [phase ?disk]
      (local dir (f.mkdir (.. tmp "/" phase)))
      (local raw (.. dir "/sqlite.raw"))
      (when ?disk (p.write raw ?disk))
      (local crash (or (= phase :prepared) (= phase :claimed) (= phase :direct)))
      (local args (f.command dir "sql/grants.fnl" {:GRANT_PHASE phase} (if crash fault f.root)))
      (fn inspect [marker]
        (assert (= marker (if (= phase :claimed) :claimed :prepared)))
        (local data (p.read raw))
        (assert (= (string.sub data 1049089 1049104) "SQLite format 3\0"))
        (assert (= (string.sub data 1572865 1573376) (string.rep "\0" 512)))
        data)
      (local before (if crash (f.crash args inspect) (do (local output (p.run args 25)) (io.write output) nil)))
      (f.missing (.. dir "/sponsors.sqlite"))
      (local result (p.read raw))
      (when crash (assert (= before result)) (print "PASS committed grant before credit" phase))
      result)
    (boot :reuse (boot :recover (boot :prepared)))
    (boot :retry (boot :direct))
    (boot :uncertain (boot :claimed))))
