;; Boot fresh guest compaction and actor trials without touching desktop images.
(local p (require :host.probe))
(local d "build/vz/ipc/")
(local runs (assert (math.tointeger (or (. arg 1) 9))))
(local report (= "--report" (. arg 2)))
(assert (and (<= 1 runs 100) (or report (not (. arg 2)))))
(local prefix (string.sub (p.read "build/vz/desktop.img") 1 0x20000))
(local trial (p.read (.. d "deep_trial.bin")))
(local samples ["vcpus,boot,depth,first_ns,last_ns,level_ns,copy_ns,threshold,trip,retain_ns,auto_ns,warm_ns,mixed_mount_ns,create_ns,plain_mount_ns,turn_ns,reap_ns,fresh_ns"])
(fn boot [cpus round]
  (local file (.. d "deep-" cpus "-" round ".raw"))
  (when (not report)
    (local img (.. d "deep.img"))
    (with-open [f (assert (io.open img :wb))]
      (assert (f:write prefix (string.pack "<I8I8I8I8I8I8I8" 3 47 60000 0 11 60000 cpus)))
      (assert (f:seek :set 0x21000)) (assert (f:write trial))
      (assert (f:seek :set 0x117ffff)) (assert (f:write "\0")))
    (p.write file (p.run ["env" "-u" "CADET_STATION" "-u" "CADET_TEST_STALE_REPLY"
                          (.. d "machine") (tostring cpus) img (.. d "a.raw") (.. d "b.raw")] 30)))
  (local bytes (p.read file))
  (assert (= (length bytes) (* 23 8)) (.. "incomplete hierarchy report " file))
  (local (n hz count depth early late total copy threshold trip retain auto warm
            mc mm mt mr pc pm pt pr free version)
         (string.unpack (.. "<" (string.rep "I8" 23)) bytes))
  (assert (and (= n cpus) (> hz 0) (= count 128) (= depth 4096) (= free 8)
               (> version (* depth 3))
               (> (math.min early late total copy retain auto warm mc mm mt mr pc pm pt pr) 0)))
  (local expect (if (> mm pm) (math.ceil (/ copy (- mm pm))) 0))
  (assert (and (= threshold expect) (= trip (if (< 0 expect count) (+ 1 expect) 0))))
  (fn ns [ticks divisor] (/ (* ticks 1e9) hz (or divisor count)))
  (local row [(ns early) (ns late) (ns total depth) (ns copy) threshold trip
              (ns retain) (ns auto) (ns warm) (ns mm)
              (ns pc) (ns pm) (ns pt) (ns pr) (ns (+ pc pm pt pr))])
  (table.insert samples (.. cpus "," round "," depth "," (table.concat row ",")))
  row)
(local stats {4 {} 10 {}})
(for [round 1 runs]
  (each [_ cpus (ipairs (p.order [4 10] (= 0 (% round 2))))]
    (each [k v (ipairs (boot cpus round))]
      (local s (. stats cpus))
      (tset s k (or (. s k) []))
      (table.insert (. s k) v))))
(p.printf "PASS %d boots, 4096 levels, four-way join, conflict, held lease, full pool, reclamation" (* runs 2))
(p.printf "Medians (ns except threshold and trip) first last level copy threshold trip retain auto warm mixed-mount create plain-mount turn reap fresh")
(each [_ cpu (ipairs [4 10])]
  (p.printf "%d CPUs   %s" cpu (table.concat
    (icollect [_ column (ipairs (. stats cpu))] (string.format "%.2f" (p.median column))) "  ")))
(p.write (.. d "depth.csv") (.. (table.concat samples "\n") "\n"))
