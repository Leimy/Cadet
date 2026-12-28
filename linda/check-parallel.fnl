(assert (not (. arg 1)) "run without arguments on disposable local guests")
(local f (require :net.fixture))
(local h (require :host))
(local p (require :host.probe))
(local t (require :display.harness))
(local reference ((. (require :linda.mandelbrot) :compute) 0 1))
(fn trial [names]
  (var elapsed nil)
  (f.run (fn [root]
    (f.clients root names true (fn [desks]
      (local sessions [])
      (each [i d (ipairs desks)]
        (t.edit d.root d "(local boot (. (c.network) :boot))
(c.deposit :uplink 400 boot)
(each [_ a (ipairs [:nic :ipv4 :udp :application])]
  (assert (= :funded (. (c.refuel a :uplink 100 (.. boot \"-\" a)) :status))))")
        (local script (.. d.root "/worker.fnl"))
        (p.write script (.. "((. (require :linda.mandelbrot) :worker) cadet :" (. names i) ")\n"))
        (table.insert sessions [d.root d script]))
      (local a (. desks 1))
      (t.edit a.root a "((. (require :linda.mandelbrot) :produce) c)")
      (local start (h.now))
      (t.consoles sessions)
      (set elapsed (/ (- (h.now) start) 1e9))
      (t.edit a.root a (string.format "((. (require :linda.mandelbrot) :reduce) c %d %d)" reference (length names)))
      (assert (= 18 (. (f.manage :status) :cursor)))))))
  elapsed)
(local solo (trial [:a]))
(local duo (trial [:a :b]))
(p.printf "Worker wall time including REPL start and Station calls, one %.3fs, two %.3fs, %.2fx"
          solo duo (/ solo duo))
