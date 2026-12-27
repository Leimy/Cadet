;; One privileged image, independent initial actor ELF and board grant.
(local p (require :host.probe))
(local fmt string.format)
(local opts (p.options {:tcg true :hvf true}
                       {:cpus [4 36] :spare [0 7] :ms [1 1000]
                        :check true :schedule true :parallel true :no-create true} :hvf))
(assert (<= (length (icollect [_ k (ipairs [:check :schedule :parallel :no-create])] (and (. opts k) k))) 1)
        "choose one launch mode")
(local cpus (or opts.cpus 4))
(local dir "build/native/initial")
(local tcg (= opts.engine :tcg))
(fn boot [actor spare ms mask ?trace ?issuer ?period]
  (local cmd (p.qemu opts.engine true cpus))
  (p.extend cmd ["-serial" :stdio "-kernel" "kernel.img" "-device" (.. "loader,file=" actor ".elf")])
  (local images (if (= actor :director) [:worker :policy] []))
  (each [_ name (ipairs images)] (p.extend cmd ["-device" (.. "loader,file=" name ".elf")]))
  (each [i n (ipairs [mask spare ms (length images) (or ?issuer 0) (or ?period 0)])]
    (p.extend cmd ["-device" (fmt "loader,addr=%#x,data=%d,data-len=8" (+ 0x400a0000 (* 8 (- i 1))) n)]))
  (when (and tcg ?trace) (p.extend cmd ["-d" :int "-D" (.. actor ".trace")]))
  (local out (p.run cmd 10 dir))
  (local clean (string.gsub out "\r\n" "\n"))
  clean)
(fn lines [out] (io.write out) (icollect [line (string.gmatch out "[^\n]+")] line))
(fn trace [name] (p.read (.. dir "/" name ".trace")))
(fn schedule [spare ms]
  (assert (and (>= spare 2) (>= ms 25)) "need two spare contexts and at least 25 ms")
  (local out (boot :director spare ms 3 true))
  (local rows (lines out))
  (assert (and (= (length rows) 8) (= (p.count out "PASS ") 6)
               (string.find (. rows 4) "owner collected 42 after two turns" 1 true)))
  (local (a b c) (string.match (. rows 5) "^scheduler ticks=(%d+) worker ticks=(%d+) owner balance=(%d+)$"))
  (assert (and (> (tonumber a) 0) (> (tonumber b) 0) (> (tonumber c) 0)))
  (when tcg
    (local log (trace :director))
    (assert (and (= 2 (p.count log "[Data Abort]")) (>= (p.count log "[IRQ]") 2)))
    (p.same (icollect [v (string.gmatch log "FAR (0x%x+)")] v) ["0x4022c000" "0x40237ff8"])
    (print "PASS EL0 fault addresses and both hardware timer interrupts")))
(fn chain [spare ms]
  (local rows (lines (boot :chain spare ms 3 true)))
  (local n (+ spare 1))
  (assert (and (= (length rows) (* 2 n)) (= (. rows (* 2 n)) (.. "instances=" n))))
  (local budgets [])
  (for [i 0 spare]
    (local pattern (fmt "^enter depth=%d rights=3 free=%d ticks=(%%d+)$" i (- spare i)))
    (local grant (assert (tonumber (string.match (. rows (+ 1 i)) pattern))))
    (when (> i 0)
      (local prev (. budgets i))
      (assert (= grant (- prev (// prev 8)))))
    (table.insert budgets grant))
  (var remaining (. budgets n))
  (for [i (- spare 1) 0 -1]
    (local (a b) (string.match (. rows (- (* 2 n) 1 i))
                               (fmt "^resume depth=%d child%%-returned=(%%d+) balance=(%%d+)$" i)))
    (local (refund balance) (values (tonumber a) (tonumber b)))
    (assert (and (> refund 0) (<= refund remaining)
                 (<= refund balance (+ refund (- (. budgets (+ i 1)) (. budgets (+ i 2)))))))
    (set remaining balance))
  (when tcg
    (local log (trace :chain))
    (assert (= n (p.count log "to AArch64 EL0 PC 0x400a1000") (p.count log "0x56000002")))
    (assert (= spare (p.count log "0x56000001")))))
(fn check []
  (chain 2 100) (chain 7 250)
  (local denied (boot :chain 2 100 2))
  (assert (and (string.match denied "constructor denied\n?$") (= 1 (p.count denied "enter "))))
  (each [_ [free ms mask] (ipairs [[48 100 3] [2 0 3] [2 100 4]])]
    (assert (= "" (boot :chain free ms mask))))
  (each [_ [mask issuer period] (ipairs [[3 2 0] [3 3 0] [2 3 100] [2 1 0] [3 0 200] [3 1 99]])]
    (assert (= "" (boot :chain 2 100 mask false issuer period))))
  (assert (= "" (boot :director 2 100 3 false 3 100)))
  (print "PASS invalid grants, endowments and periods refused")
  (assert (= "waiting for initial timer\n" (boot :audit 0 50 2 true)))
  (when tcg
    (local log (trace :audit))
    (assert (and (> (p.count log "[IRQ]") 0) (= 0 (p.count log "[SVC]")))))
  (print "PASS initial actor is preemptible")
  (local audit (boot :audit 2 250 3 true))
  (assert (= 5 (length (lines audit)) (p.count audit "PASS ")))
  (when tcg
    (local log (trace :audit))
    (assert (and (= (p.count log "[Data Abort]") 1) (string.find log "FAR 0x400d0018" 1 true)
                 (> (p.count log "[IRQ]") 0))))
  (schedule 2 100))
(local spare (or opts.spare 2))
(local ms (or opts.ms 100))
(if opts.parallel
    (let [out (boot :parallel 3 250 3)]
      (io.write out)
      (assert (and (string.find out (fmt "online=%d\nPEs 1 2 %d" cpus (- cpus 1)) 1 true)
                   (= 2 (p.count out "PASS ")))))
    opts.check (check)
    opts.schedule (schedule spare ms)
    (io.write (boot :chain spare ms (if opts.no-create 2 3))))
