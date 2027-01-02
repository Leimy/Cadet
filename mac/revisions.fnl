;; Each boot creates a fresh sealed block. Only counts and times cross vsock.
(local p (require :host.probe))
(local d "build/vz/ipc/")
(local runs (assert (math.tointeger (or (. arg 1) 9))))
(local report (= "--report" (. arg 2)))
(assert (and (<= 1 runs 100) (or report (not (. arg 2)))))
(local prefix (string.sub (p.read "build/vz/desktop.img") 1 0x20000))
(local trial (p.read (.. d "revision_trial.bin")))
(local scenarios [[4 2] [4 3] [10 9]])
(local fields [:seal :share-all :slowest-scan :fork :fork-first-put :repeat-put])
(local samples ["cpus,readers,boot,seal_ns,grant_all_ns,slowest_scan_ns,fork_ns,fork_first_put_ns,repeat_put_ns"])
(fn boot [cpus readers round]
  (local file (.. d "revision-" cpus "-" readers "-" round ".raw"))
  (when (not report)
    (local img (.. d "revision.img"))
    (with-open [f (assert (io.open img :wb))]
      (assert (f:write prefix (string.pack "<I8I8I8I8I8I8I8" 3 47 60000 0 11 60000 cpus)))
      (assert (f:seek :set 0x21000)) (assert (f:write trial))
      (assert (f:seek :set 0x83000)) (assert (f:write (string.pack "<I8" readers)))
      (assert (f:seek :set 0x117ffff)) (assert (f:write "\0")))
    (p.write file (p.run ["env" "-u" "CADET_STATION" "-u" "CADET_TEST_STALE_REPLY"
                          (.. d "machine") (tostring cpus) img (.. d "a.raw") (.. d "b.raw")] 30)))
  (local bytes (p.read file))
  (assert (= (length bytes) 96) (.. "incomplete EL0 report from " file))
  (local (n hz count revision seal grant slowest elapsed fork edit again dirty)
    (string.unpack (.. "<" (string.rep "I8" 12)) bytes))
  (assert (and (= n cpus) (= count readers) (= revision 2) (= dirty 1)
               (> hz 0) (>= elapsed slowest) (> (math.min seal grant slowest fork edit again) 0)))
  (local row (icollect [_ ticks (ipairs [seal grant slowest (/ fork 4096) (/ edit 512) (/ again 4096)])]
               (/ (* ticks 1e9) hz)))
  (table.insert samples (.. cpus "," readers "," round "," (table.concat row ",")))
  row)
(local stats (icollect [_ (ipairs scenarios)] (icollect [_ (ipairs fields)] [])))
(for [round 1 runs]
  (each [_ i (ipairs (p.order [1 2 3] (= 0 (% round 2)) (- round 1)))]
    (local [cpus readers] (. scenarios i))
    (local row (boot cpus readers round))
    (each [k v (ipairs row)] (table.insert (. stats i k) v))))
(p.printf "PASS %d boots, sealed 512 pages, one private page, previous writer and reader stores faulted, ungranted read faulted, late reader verified" (* runs 3))
(p.printf "Median ns   %s" (table.concat fields "  "))
(each [i xs (ipairs stats)]
  (local [cpus readers] (. scenarios i))
  (p.printf "%2d CPU %d readers %s" cpus readers
    (table.concat (icollect [_ column (ipairs xs)] (string.format "%.2f" (p.median column))) "  ")))
(p.write (.. d "revisions.csv") (.. (table.concat samples "\n") "\n"))
