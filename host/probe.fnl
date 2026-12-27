;; Common direct-boot harness. Results are arrays in guest register order.
(local host (require :host))
(local fmt string.format)
(fn printf [format ...] (print (fmt format ...)) (io.flush))
(fn read [path]
  (with-open [f (assert (io.open path :rb))] (assert (f:read :a))))
(fn write [path bytes]
  (with-open [f (assert (io.open path :wb))] (assert (f:write bytes)) (assert (f:flush))))
(fn run [argv ?timeout ?cwd ?input]
  (local (out ms status err) (host.run argv (or ?timeout 15) ?cwd ?input))
  (assert (= status 0) (fmt "%s exited %d\n%s%s" (. argv 1) status err out))
  (values out ms err))
(fn extend [a b] (each [_ v (ipairs b)] (table.insert a v)) a)
(fn order [xs reverse ?offset]
  (local n (length xs))
  (fcollect [i 0 (- n 1)]
    (. xs (+ 1 (% (+ (or ?offset 0) (if reverse (- n 1 i) i)) n)))))
(fn median [xs]
  (local sorted (order xs false))
  (table.sort sorted)
  (local mid (// (+ (length xs) 1) 2))
  (/ (+ (. sorted mid) (. sorted (+ mid (- 1 (% (length xs) 2))))) 2))
(fn delta [xs ys] (median (icollect [i x (ipairs xs)] (- x (. ys i)))))
(fn options [engines ?spec ?default]
  (local opts {})
  (var i 1)
  (while (<= i (length arg))
    (local v (. arg i))
    (if (string.find v "^%-%-")
        (let [k (string.sub v 3)
              spec (assert (and ?spec (. ?spec k)) (.. "unexpected option " v))]
          (if (= spec true) (tset opts k true)
              (do (set i (+ i 1))
                  (local n (math.tointeger (. arg i)))
                  (assert (and n (<= (. spec 1) n (or (. spec 2) math.maxinteger))) v)
                  (tset opts k n))))
        (do (assert (and (not opts.engine) (. engines v)) (.. "unexpected argument " v))
            (set opts.engine v)))
    (set i (+ i 1)))
  (set opts.engine (or opts.engine ?default (error "supply a supported engine")))
  opts)
(local engines {:tcg true :hvf true :vz true})
(fn qemu [engine ?gic ?cores]
  ["qemu-system-aarch64" "-machine" (if ?gic "virt,gic-version=3" "virt")
   "-cpu" (if (= engine :hvf) :host "cortex-a53") "-accel" engine
   "-smp" (tostring (or ?cores 1)) "-m" "1G" "-nodefaults" "-display" :none "-nic" :none "-no-reboot"])
(fn boot [engine path ?log ?gic]
  (local vz (= engine :vz))
  (local argv (if vz [(or (os.getenv "NINE_VZ") (.. (os.getenv :HOME) "/srcs/9vz/9vz"))
                      "-nonet" "-cpus" "1" "-mem" "1"]
                  (qemu engine ?gic)))
  (when ?log (assert (= engine :tcg)) (extend argv ["-d" :int "-D" ?log]))
  (local (_ ms stderr) (run (extend argv ["-kernel" (.. path ".img")])))
  (when vz (assert (string.find stderr "state: stopped" 1 true) stderr))
  ms)
(fn count [s token]
  (var n 0)
  (var at 1)
  (while at
    (local (_ last) (string.find s token at true))
    (when last (set n (+ n 1)))
    (set at (and last (+ 1 last))))
  n)
(fn same [xs ys]
  (assert (= (length xs) (length ys)) (.. "unexpected sequence: " (table.concat xs " ")))
  (each [i x (ipairs xs)]
    (assert (= x (. ys i)) (fmt "item %d: got %s, expected %s" i x (. ys i)))))
(fn symbols [dis]
  (collect [pc name (string.gmatch (.. "\n" dis) "\n(%x+) <([%w_]+)>:")] name (tonumber pc 16)))
(fn trace [path ?log]
  (local log (read (or ?log (.. path ".log"))))
  (assert (string.find log "handled as PSCI call" 1 true) "missing PSCI shutdown")
  (local addr (symbols (read (.. path ".dis"))))
  (local pcs (icollect [pc (string.gmatch log "Exception return from AArch64 EL1 to AArch64 EL0 PC (0x%x+)")] (tonumber pc)))
  (local irq (icollect [pc (string.gmatch log "%[IRQ%][^%[]-with ELR (0x%x+)")] (tonumber pc)))
  {: log : addr : pcs : irq})
(fn path [t names]
  (same t.pcs (icollect [_ k (ipairs names)] (if (= (type k) :number) k (assert (. t.addr k) k)))))
(fn ipc [t ?el0]
  (local expected (if ?el0 3 7))
  (assert (= expected (count t.log "from EL0 to EL1") (length t.pcs)))
  (same (icollect [v (string.gmatch t.log "with ESR 0x15/(0x%x+)")] v)
        (fcollect [i 1 expected] (if (= i expected) "0x56000001" "0x56000000")))
  (if ?el0
      (let [elr (icollect [pc (string.gmatch t.log "with ELR (0x%x+)")] (tonumber pc))]
        (assert (and (= 3 (count t.log "[SVC]")) (>= (length elr) 3)))
        (same [(. t.pcs 2) (. t.pcs 3)] [(. elr 1) (. elr 2)]))
      (path t [:client :denied :server :received :resumed :stale :received]))
  (print "PASS EL0 trace"))
(fn verify [engine dir]
  (local log (and (= engine :tcg) (.. dir "/trace.log")))
  (local file (.. dir "/probe"))
  (boot engine file log)
  (when log (ipc (trace file log))))
(fn pair [engine dir reverse]
  (local ms (collect [_ name (ipairs (order [:probe :million] reverse))]
              name (boot engine (.. dir "/" name))))
  (values (/ (* 1e6 (- ms.million ms.probe)) 999998) ms.probe ms.million))
{: read : write : run : printf : extend : order : median : delta : options : engines : qemu
 : boot : count : same : symbols : trace : path : ipc : verify : pair}
