;; Boot fresh guest revision trees without touching desktop images.
(local p (require :host.probe))
(local d "build/vz/ipc/")
(local runs (assert (math.tointeger (or (. arg 1) 9))))
(local report (= "--report" (. arg 2)))
(assert (and (<= 1 runs 100) (or report (not (. arg 2)))))
(local prefix (string.sub (p.read "build/vz/desktop.img") 1 0x20000))
(local trial (p.read (.. d "tree_trial.bin")))
(local samples ["vcpus,boot,iterations,bind_ns,edit_ns,publish_ns,drop_ns,sum_ns,pages_ns,words_ns,conflict_ns,plain_read_ns,split_read_ns"])
(fn boot [cpus round]
  (local file (.. d "tree-" cpus "-" round ".raw"))
  (when (not report)
    (local img (.. d "tree.img"))
    (with-open [f (assert (io.open img :wb))]
      (assert (f:write prefix (string.pack "<I8I8I8I8I8I8I8" 3 47 60000 0 11 60000 cpus)))
      (assert (f:seek :set 0x21000)) (assert (f:write trial))
      (assert (f:seek :set 0x117ffff)) (assert (f:write "\0")))
    (p.write file (p.run ["env" "-u" "CADET_STATION" "-u" "CADET_TEST_STALE_REPLY"
                          (.. d "machine") (tostring cpus) img (.. d "a.raw") (.. d "b.raw")] 30)))
  (local bytes (p.read file))
  (assert (= (length bytes) 104) (.. "incomplete revision tree report " file))
  (local (n hz count bind edit publish drop pages words conflict plain split free)
         (string.unpack (.. "<" (string.rep "I8" 13)) bytes))
  (assert (and (= n cpus) (> hz 0) (= count 128) (= free 8) (> (math.min bind edit publish drop pages words conflict plain split) 0)))
  (local row (icollect [_ ticks (ipairs [bind edit publish drop (+ bind edit publish drop)
                                        pages words conflict (/ plain 512) (/ split 512)])] (/ (* ticks 1e9) hz count)))
  (table.insert samples (.. cpus "," round "," count "," (table.concat row ",")))
  row)
(local stats {4 [[] [] [] [] [] [] [] [] [] []] 10 [[] [] [] [] [] [] [] [] [] []]})
(for [round 1 runs]
  (each [_ cpus (ipairs (p.order [4 10] (= 0 (% round 2))))]
    (each [k v (ipairs (boot cpus round))] (table.insert (. stats cpus k) v))))
(p.printf "PASS %d boots, siblings and descendants, failed editor, reader pin, zeroed reuse, stale handles, pool exhaustion, three-way merges, conflict on word 511, all eight frames free" (* runs 2))
(p.printf "Median per operation (ns)  bind  edit  publish  drop  sum  pages  words  conflict  plain-read  split-read")
(each [_ cpu (ipairs [4 10])]
  (p.printf "%d CPUs   %s" cpu (table.concat
    (icollect [_ column (ipairs (. stats cpu))] (string.format "%.2f" (p.median column))) "  ")))
(p.write (.. d "trees.csv") (.. (table.concat samples "\n") "\n"))
