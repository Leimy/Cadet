;; Guest accounting experiments. QEMU sends one 64-bit hexadecimal word per line.
(local p (require :host.probe))
(fn config [?steps]
  (local opts (p.options {:hvf true :tcg true :steps ?steps} {:runs [1]}))
  (set opts.runs (or opts.runs 1))
  opts)
(fn guest [engine file ?opts]
  (local opts (or ?opts {}))
  (local steps (= engine :steps))
  (local log (or opts.log (.. file ".log")))
  (local args (p.qemu (if steps "tcg,one-insn-per-tb=on" engine) true opts.cpus))
  (p.extend args ["-serial" :stdio "-kernel" (.. file ".img")])
  (local traced (and (= engine :tcg) (not opts.quiet)))
  (if steps (p.extend args ["-icount" "shift=0" "-d" "int,exec,nochain"
                            "-dfilter" "0x40080000..0x40082fff" "-D" log])
      traced (p.extend args ["-d" :int "-D" log]))
  (local raw (p.run args (or opts.timeout 5)))
  (local words (icollect [line (string.gmatch raw "[^\r\n]+")] (assert (tonumber line 16) line)))
  (assert (= (length words) (or opts.size 16)) (.. "unexpected report for " file "\n" raw))
  (local t (and (or steps traced) (p.trace file log)))
  (values words t (if t t.addr (not opts.quiet) (p.symbols (p.read (.. file ".dis"))))))
(fn at [xs item] (var index nil)
  (each [i x (ipairs xs) &until index] (when (= item x) (set index i))) index)
(fn occurrences [xs item]
  (accumulate [n 0 _ x (ipairs xs)] (+ n (if (= x item) 1 0))))
(fn loop-pc [pc base width] (and (<= base pc (+ base width)) (= 0 (% (- pc base) 4))))
(fn sum [xs ?start ?end]
  (var n 0)
  (for [i (or ?start 1) (or ?end (length xs))] (set n (+ n (. xs i)))) n)
(fn ms [hz ticks] (icollect [_ v (ipairs ticks)] (/ (* 1000 v) hz)))
(fn triangle [n] (// (* n (+ n 1)) 2))
(fn same-images [dir scenarios ?mask]
  (var first nil)
  (each [_ scenario (ipairs scenarios)]
    (local img (p.read (.. dir "/" scenario ".img")))
    (local body (if ?mask (?mask img) (.. (string.sub img 1 12288) (string.sub img 16385))))
    (assert (or (not first) (= first body)) (.. "unexpected image difference: " scenario))
    (set first body)))
(fn samples [opts scenarios run report ?sequential]
  (local rows (collect [_ name (ipairs scenarios)] name []))
  (fn sample [name] (table.insert (. rows name) (run opts.engine name)))
  (if ?sequential
      (each [_ name (ipairs scenarios)] (for [i 1 opts.runs] (sample name)))
      (for [i 1 opts.runs] (each [_ name (ipairs (p.order scenarios (= 0 (% i 2))))] (sample name))))
  (p.printf "%s medians of %d runs" opts.engine opts.runs)
  (each [_ name (ipairs scenarios)]
    (local records (. rows name))
    (local last (. records opts.runs))
    (local medians (fcollect [i 1 (length last)] (p.median (icollect [_ row (ipairs records)] (. row i)))))
    (report name medians last)))
{: config : guest : at : occurrences : loop-pc : sum : ms : triangle : same-images : samples}
