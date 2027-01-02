;; Compare completed requests. All clocks and payload checks run in EL0.
(local p (require :host.probe))
(local d "build/vz/ipc/")
(local runs (assert (math.tointeger (or (. arg 1) 5))))
(local report (= "--report" (. arg 2)))
(assert (and (<= 1 runs 100) (or report (not (. arg 2)))))
(local prefix (string.sub (p.read "build/vz/desktop.img") 1 0x20000))
(local trial (p.read (.. d "buffer_trial.bin")))
(local sizes [8 64 4096 65536 1048576])
(local names [:mailbox :register :ring :move])
(local tags [1 2 3 4 11 12 13 14])
(fn boot [tag cpus round]
  (local file (.. d "buffer-" cpus "-" tag "-" round ".raw"))
  (when (not report)
    (local img (.. d "buffer.img"))
    (with-open [f (assert (io.open img :wb))]
      (assert (f:write prefix (string.pack "<I8I8I8I8I8I8I8" 3 47 60000 0 11 60000 cpus)))
      (assert (f:seek :set 0x21000)) (assert (f:write trial))
      (assert (f:seek :set 0x83000)) (assert (f:write (string.pack "<I8" tag)))
      (assert (f:seek :set 0x117ffff)) (assert (f:write "\0")))
    (p.printf "CPUs %d trial %d boot %d" cpus tag round)
    (p.write file (p.run ["env" "-u" "CADET_STATION" "-u" "CADET_TEST_STALE_REPLY"
                           (.. d "machine") (tostring cpus) img (.. d "a.raw") (.. d "b.raw")] 30)))
  (local bytes (p.read file))
  (assert (= (length bytes) 104) (.. "incomplete EL0 report for " file))
  (local (which hz n) (string.unpack "<I8I8I8" bytes))
  (assert (and (= (length bytes) 104) (= which tag) (= n cpus) (> hz 0)))
  (when (= tag 0)
    (p.printf "PASS 32 rounds, CPU %d -> CPU 0 move -> CPU %d old writer fault and unchanged receiver data" (- cpus 1) (- cpus 1)))
  (when (> tag 0)
    (icollect [k size (ipairs sizes)]
      (let [(count ticks) (string.unpack "<I8I8" bytes (+ 25 (* 16 (- k 1))))]
        (assert (and (> count 0) (> ticks 0)))
        (/ (* 1e9 ticks) hz count)))))
(local results {})
(local samples ["placement,mechanism,bytes,boot,ns_per_message"])
(each [_ n (ipairs [4 10])] (boot 0 n 0))
(for [round 1 runs]
  (each [_ tag (ipairs (p.order tags (= 0 (% round 2)) (- round 1)))]
    (local row (boot tag 4 round))
    (when (not (. results tag)) (tset results tag (icollect [_ (ipairs sizes)] [])))
    (each [i v (ipairs row)]
      (table.insert (. results tag i) v)
      (table.insert samples (string.format "%s,%s,%d,%d,%.4f" (if (> tag 10) :cross :same)
                                           (. names (% tag 10)) (. sizes i) round v)))))
(p.write (.. d "buffers.csv") (.. (table.concat samples "\n") "\n"))
(p.printf "Median of %d boot means, ns per message including response" runs)
(p.printf "%-15s %12d %12d %12d %12d %12d" "bytes" (table.unpack sizes))
(each [_ tag (ipairs tags)]
  (p.printf "%s %-9s %s" (if (> tag 10) :cross :same) (. names (% tag 10))
    (table.concat (icollect [_ xs (ipairs (. results tag))] (string.format "%12.1f" (p.median xs))) " ")))
