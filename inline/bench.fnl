(local p (require :host.probe))
(local engine (. (p.options {:hvf true :vz true}) :engine))
(local variants [:value-plain :inout-plain :value-inline :inout-inline])
(with-open [csv (assert (io.open (.. "build/inline/" engine ".csv") :w))]
  (csv:write "test,build,round,short_ms,long_ms,delta_ms\r\n")
  (each [_ test (ipairs [:fixed :trace])]
    (fn image [v key] (.. "build/inline/" test "/" v "/" key))
    (local samples (collect [_ v (ipairs variants)] v []))
    (each [_ v (ipairs variants)] (p.boot engine (image v :short)))
    (for [i 1 6]
      (each [_ v (ipairs (p.order variants (= 0 (% i 2))))]
        (local a (p.boot engine (image v :short)))
        (local b (p.boot engine (image v :long)))
        (table.insert (. samples v) (- b a))
        (assert (csv:write (table.concat [test v i a b (- b a)] ",") "\r\n"))
        (assert (csv:flush))))
    (each [_ v (ipairs variants)]
      (local xs (. samples v))
      (p.printf "%s %s %s: %.2f ms (%.2f to %.2f)" engine test v (p.median xs)
                (math.min (table.unpack xs)) (math.max (table.unpack xs))))))
