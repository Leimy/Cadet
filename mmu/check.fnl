(local p (require :host.probe))
(local engine (. (p.options p.engines) :engine))
(local cases ["both stacks readable" "kernel read" "table write" "text write"
              "client reads server stack" "server reads client stack"])
(each [_ mode (ipairs [:shared :split])]
  (local shared (= mode :shared))
  (for [i (if shared 0 1) (if shared 3 5)]
    (local path (.. "build/mmu/" mode "/test" i))
    (local log (and (= engine :tcg) (.. path ".log")))
    (p.boot engine path log)
    (when log
      (local data (p.read log))
      (assert (and (= (p.count data "[Data Abort]") (if (= i 0) 0 1))
                   (string.find data "handled as PSCI call" 1 true)) data))
    (print engine mode (. cases (+ i 1)) (if (= i 0) :allowed :blocked))))
