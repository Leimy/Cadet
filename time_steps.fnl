(local p (require :host.probe))
(local engine (. (p.options p.engines) :engine))
(local roots {:value "build" :inout "build/inout"})
(local samples {:value [] :inout []})
(each [_ dir (pairs roots)] (p.boot engine (.. dir "/probe")))
(for [i 1 6]
  (each [_ key (ipairs (p.order [:value :inout] (= 0 (% i 2))))]
    (local a (p.boot engine (.. (. roots key) "/probe")))
    (local b (p.boot engine (.. "build/inout/" key)))
    (table.insert (. samples key) (- b a))
    (p.printf "%-5s short %7.2f long %7.2f delta %7.2f ms" key a b (- b a))))
(local old (p.median samples.value))
(local new (p.median samples.inout))
(p.printf "%s: median %.2f vs %.2f ms, %.1f%% less time" engine old new (* 100 (/ (- old new) old)))
