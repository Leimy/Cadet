;; Rotate wake policies and alternate workload order between rounds.
(local host (require :host))
(local p (require :host.probe))
(local modes ["500" "50" :ipi500 :ipi])
(local cases [:small :idle :large :spaced])
(local engine (or (. arg 1) :hvf))
(local rounds (math.tointeger (or (. arg 2) 8)))
(assert (and (<= (length arg) 2) (or (= engine :hvf) (= engine :tcg)) rounds (> rounds 0))
        "usage: ./fnl net/bench.fnl [hvf|tcg] [rounds]")
(local dir (.. "build/net/" engine))
(p.run ["mkdir" "-p" dir])
(local path (.. dir "/bench.csv"))
(local data (collect [_ mode (ipairs modes)] mode (collect [_ k (ipairs cases)] k [])))
(fn run [mode workload]
  (local before (host.cpu))
  (local (stdout _ err) (p.run ["build/net/peer" engine :bench mode workload]))
  (local cpu (- (host.cpu) before))
  (local out (.. stdout "\n" err))
  (assert (out:find "PASS four EL0" 1 true) out)
  (local (duration ipis) (out:match "BURST (%d+) (%d+)"))
  (local times (icollect [v (out:gmatch "RTT (%d+)")] (tonumber v)))
  (assert (and duration (= 32 (length times)) (> (math.min (table.unpack times)) 0)) out)
  (local idle ["" "" ""])
  (when (= workload :idle)
    (local (waits quiet) (out:match "IDLE_WAITS (%d+) (%d+)"))
    (tset idle 1 (tonumber (assert (out:match "IDLE_CPU_NS (%d+)"))))
    (tset idle 2 (tonumber waits)) (tset idle 3 (assert quiet)))
  {: cpu :duration (tonumber duration) :ipis (tonumber ipis) : times : idle})
(with-open [f (assert (io.open path :w))]
  (f:write "round,mode,case,host_cpu_s,burst_ns,ipis,"
           (table.concat (fcollect [i 0 31] (.. "rtt_ns_" i)) ",")
           ",idle_qemu_ns,timed_waits,common_wfi_us\r\n")
  (for [i 0 (- rounds 1)]
    (each [_ mode (ipairs (p.order modes false i))]
      (each [_ workload (ipairs (p.order cases (= 1 (% i 2))))]
        (local row (run mode workload))
        (table.insert (. data mode workload) row)
        (assert (f:write (table.concat [i mode workload row.cpu row.duration row.ipis
                                       (table.concat row.times ",") (table.concat row.idle ",")] ",") "\r\n"))
        (assert (f:flush))))
    (p.printf "%s round %d/%d" engine (+ 1 i) rounds)))
(print "mode    workload    n   median ms   p95 ms   payload Mbit/s   received IPIs")
(each [_ mode (ipairs modes)]
  (each [_ workload (ipairs cases)]
    (local times [])
    (var duration 0) (var ipis 0)
    (each [_ row (ipairs (. data mode workload))]
      (set duration (+ duration row.duration)) (set ipis (+ ipis row.ipis))
      (each [_ t (ipairs row.times)] (table.insert times (/ t 1e6))))
    (table.sort times)
    (local n (length times))
    (p.printf "%-6s  %-7s %5d %11.3f%9.3f%17.2f%16d" mode workload n (p.median times)
              (. times (math.ceil (* n 0.95))) (/ (* (if (= workload :large) 1472 64) 8000 n) duration) ipis))
  (local idle (. data mode :idle))
  (p.printf "%s median first echo after 900 ms idle = %.3f ms" mode
            (/ (p.median (icollect [_ x (ipairs idle)] (. x.times 1))) 1e6))
  (p.printf "%s median timed waits during pause = %g" mode (p.median (icollect [_ x (ipairs idle)] (. x.idle 2))))
  (local cpu (/ (p.median (icollect [_ x (ipairs idle)] (. x.idle 1))) 1e6))
  (p.printf "%s median QEMU CPU for 900 ms idle = %s ms" mode
            (if (< cpu 0.001) "<0.001" (string.format "%.3f" cpu))))
(print path)
