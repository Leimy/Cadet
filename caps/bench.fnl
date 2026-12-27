(local p (require :host.probe))
(local verify (require :caps.verify))
(local opts (p.options p.engines {:pairs [0]}))
(each [_ mode (ipairs [:shared :split])]
  (verify opts.engine mode "build/caps")
  (local samples {:mmu [] :caps []})
  (for [i 1 (or opts.pairs 0)]
    (each [_ variant (ipairs (p.order [:mmu :caps] (= 0 (% i 2))))]
      (local ns (p.pair opts.engine (.. "build/" variant "/" mode) (>= (% (- i 1) 4) 2)))
      (table.insert (. samples variant) ns))
    (local (a b) (values (. samples.mmu i) (. samples.caps i)))
    (p.printf "%s %d static %.2f epoch %.2f delta %+.2f ns" mode i a b (- b a)))
  (when (> (or opts.pairs 0) 0)
    (p.printf "%s %s median static, epoch, paired delta (ns) %.2f %.2f %.2f"
              opts.engine mode (p.median samples.mmu) (p.median samples.caps)
              (p.delta samples.caps samples.mmu))))
