;; Verify the bytes that reached the guest disk before either crash.
(local p (require :host.probe))
(local f (require :host.fixture))
(local header "SQLite format 3\0")
(local half 524288)
(local mib (* 2 half))
(fn inspect [image phase]
  (local data (p.read image))
  (assert (= (length data) (* 2 mib)))
  (assert (= header (string.sub data (+ mib 513) (+ mib 528))))
  (fn region [offset]
    (local size (string.unpack "<I8" data (+ offset 9)))
    (assert (<= 0 size (- half 512)))
    (string.sub data (+ offset 513) (+ offset 512 size)))
  (local main (region 0))
  (assert (= header (string.sub main 1 16)))
  (if (= phase :spill)
      (let [journal (region half)]
        (assert (= (string.sub journal 1 8) (string.char 217 213 5 249 32 161 99 215)))
        (assert (and (string.find main "lost-update" 1 true) (not (string.find main "paid-before" 1 true))
                     (string.find journal "paid-before" 1 true))))
      (do
        (assert (= (string.sub data (+ half 1) (+ half 512)) (string.rep "\0" 512)))
        (assert (and (string.find main "paid-after!" 1 true) (not (string.find main "lost-update" 1 true))))))
  data)
(p.run ["./spaces/repl.sh" "--build"] 60)
(f.temporary
  (fn [root]
    (fn boot [phase ?disk]
      (local dir (f.mkdir (.. root "/" phase)))
      (local image (.. dir "/sqlite.raw"))
      (when ?disk (p.write image ?disk))
      (local args (f.command dir "sql/check.fnl" {:SQL_PHASE phase}))
      (local before (if (or (= phase :spill) (= phase :commit))
                        (f.crash args (fn [marker] (assert (= marker "")) (inspect image phase)))
                        (do (p.run args 25) nil)))
      (f.missing (.. dir "/sponsors.sqlite"))
      (if (= phase :damaged) (assert (= (string.sub (p.read image) 1 mib) (string.sub ?disk 1 mib)))
          (or (= phase :budget) (= phase :retire) (= phase :cancel)) nil
          (let [saved (inspect image phase)]
            (when before (assert (= saved before)) (print "PASS guest crash, disk unchanged" phase))
            saved)))
    (each [_ name (ipairs [:budget :retire :cancel])] (boot name) (print "PASS" name))
    (local hot (boot :spill))
    (local committed (boot :commit hot))
    (boot :verify committed)
    (local old (string.sub committed 1 mib))
    (assert (= old (string.sub (boot :upgrade old) 1 mib)))
    (boot :damaged (f.flip hot (+ half 16)))
    (print "PASS rollback, committed invoice, integrity checks, upgrade and corrupt journal refusal")))
