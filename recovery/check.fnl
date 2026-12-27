(local p (require :host.probe))
(local s (require :host.suite))
(local engine (. (p.options {:tcg true :hvf true}) :engine))
;; Admitted, refused, cleanup overruns, recovery jobs, recovery overruns.
(local cases {:pooled [[4 60 4 4 0] [0 5 0 0 0]] :split [[2 62 2 2 0] [5 0 1 1 0]]
              :stuck [[1 63 1 1 1] [5 0 1 1 0]] :hold [[1 0 0 0 0] [5 0 1 1 0]]})
(each [_ name (ipairs [:pooled :split :stuck :hold])]
  (local (words t addr) (s.guest engine (.. "build/recovery/" name)))
  (local [hz left] words)
  (local a [(table.unpack words 3 9)])
  (local b [(table.unpack words 10 16)])
  (local grant (// hz 200))
  (assert (and (> grant 0) (= (+ (. a 6) (. b 6) left) (// hz 50))))
  (each [i row (ipairs [a b])]
    (p.same [(table.unpack row 1 5)] (. cases name i))
    (assert (= (. row 6) (* (. row 4) grant)))
    (assert (>= (. row 7) (* (. row 3) grant))))
  (when t
    (var hit 0)
    (each [_ [n base] (ipairs [[(. a 3) addr.cleanup_busy] [(. a 5) addr.recovery_busy] [(. b 3) addr.cleanup_busy]])]
      (for [i 1 n]
        (set hit (+ hit 1))
        (assert (s.loop-pc (. t.irq hit) base 4))))
    (assert (= hit (length t.irq)))
    (each [_ k (ipairs [:client_a :client_b :supervisor :mux])] (assert (= 1 (s.occurrences t.pcs (. addr k)))))
    (assert (= (s.occurrences t.pcs addr.job) (+ (. a 3) (. b 3) (. a 4) (. b 4)))))
  (p.printf "%s %-6s PASS A accepted %d refused %d B accepted %d refused %d grants A/B %d/%d timeouts %d fund left %.3f ms"
            engine name (. a 1) (. a 2) (. b 1) (. b 2) (. a 4) (. b 4) (+ (. a 5) (. b 5)) (/ (* 1000 left) hz)))
