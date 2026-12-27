(local p (require :host.probe))
(local opts (p.options p.engines {:bench true :ipc true :el0 true}))
(assert (not (and opts.ipc opts.el0)) "select either --ipc or --el0")
(local engine opts.engine)
(local dir (if opts.ipc "build/ipc" opts.el0 "build/el0" "build"))
(local short (.. dir "/probe"))
(local log (and (= engine :tcg) (or opts.ipc opts.el0) (.. dir "/trace.log")))
(local elapsed (p.boot engine short log))
(when log (p.ipc (p.trace short log) opts.el0))
(p.printf "%s %s probe passed in %.2f ms" engine dir elapsed)
(when opts.bench
  (local (a b differences) (values [] [] []))
  (for [i 1 5]
    (local (_ x y) (p.pair engine dir (and opts.ipc (= 0 (% i 2)))))
    (table.insert a x) (table.insert b y) (table.insert differences (- y x))
    (p.printf "%d: %.2f ms    1,000,000: %.2f ms" (if opts.ipc 2 1) x y))
  (p.printf "Median short, long, paired difference (ms): %.2f %.2f %.2f"
            (p.median a) (p.median b) (p.median differences))
  (when opts.ipc
    (p.printf "Estimated %.2f ns per additional IPC round trip" (/ (* (p.median differences) 1e6) 999998))))
