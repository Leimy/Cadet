(local p (require :host.probe))
(local verify (require :caps.verify))
(local opts (p.options p.engines {:pairs [0]}))
(local sizes [8 4 2])
(fn root [n] (if (= n 8) "build/caps" (.. "build/caps/slots-" n)))
(each [_ mode (ipairs [:shared :split])]
  (local samples (collect [_ n (ipairs sizes)] n []))
  (each [_ n (ipairs sizes)] (verify opts.engine mode (root n)))
  (for [i 1 (or opts.pairs 0)]
    (each [_ n (ipairs (p.order sizes false (- i 1)))]
      (local ns (p.pair opts.engine (.. (root n) "/" mode) (= 0 (% i 2))))
      (table.insert (. samples n) ns)
      (p.printf "%s %s %d %d slots %.2f ns" opts.engine mode i n ns)))
  (when (> (or opts.pairs 0) 0)
    (each [_ n (ipairs sizes)]
      (local xs (. samples n))
      (p.printf "%s %s %d slots median %.2f ns paired delta vs 8 %+.2f ns"
                opts.engine mode n (p.median xs) (p.delta xs (. samples 8))))))
