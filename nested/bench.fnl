(local p (require :host.probe))
(local opts (p.options p.engines {:pairs [0]}))
(fn check [file name]
  (local t (p.trace file))
  (local expected [:client :mux :compiler])
  (local probe (= name :probe))
  (assert (= (p.count t.log "[IRQ]") (if probe 0 1)))
  (if probe
      (p.extend expected [:mux_result :received :mux_next :compiler_next :mux_result :received])
      (do (assert (= 1 (length t.irq)))
          (local offset (- (. t.irq 1) t.addr.busy))
          (assert (or (= offset 0) (= offset 4)) "IRQ outside compiler loop")
          (when (= name :manual) (p.extend expected [:cancel_handler :refused :stale_cancel]))
          (p.extend expected [:canceled :mux :compiler :inner_rejected :mux_result
                              :outer_rejected :received :mux_next :compiler_next
                              :mux_result :outer_rejected :received])))
  (p.path t expected))
(each [_ mode (ipairs [:shared :split])]
  (local dir (.. "build/nested/" mode))
  (each [_ name (ipairs (if (= opts.engine :vz) [:probe] [:probe :cancel :manual]))]
    (local file (.. dir "/" name))
    (local log (and (= opts.engine :tcg) (.. file ".log")))
    (p.boot opts.engine file log (not= name :probe))
    (when log (check file name))
    (print opts.engine mode name "passed"))
  (local results (fcollect [i 1 (or opts.pairs 0)]
                   (do (local (ns a b) (p.pair opts.engine dir (= 0 (% i 2))))
                   (p.printf "%s %d %.3f %.3f ms %.2f ns" mode i a b ns)
                   ns)))
  (when (> (length results) 0) (p.printf "%s median ns per nested call and reply %.2f" mode (p.median results))))
