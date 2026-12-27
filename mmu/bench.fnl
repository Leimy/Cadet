(local p (require :host.probe))
(local opts (p.options p.engines {:pairs [1]}))
(local modes [:off :shared :split])
(local samples (collect [_ m (ipairs modes)] m []))
(each [_ mode (ipairs modes)] (p.verify opts.engine (.. "build/mmu/" mode)))
(for [i 1 (or opts.pairs 6)]
  (each [_ mode (ipairs (p.order modes false (- i 1)))]
    (local (ns short long) (p.pair opts.engine (.. "build/mmu/" mode) (= 0 (% i 2))))
    (table.insert (. samples mode) ns)
    (p.printf "%s %d %s %.3f %.3f ms %.2f ns" opts.engine i mode short long ns)))
(each [i m (ipairs modes)]
  (p.printf "%s median %.2f ns" m (p.median (. samples m)))
  (when (> i 1)
    (local prev (. modes (- i 1)))
    (p.printf "%s - %s median paired delta %+.2f ns" m prev (p.delta (. samples m) (. samples prev)))))
