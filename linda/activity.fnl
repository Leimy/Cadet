;; A guest's clock starts at its own GO. Keep the two time bases separate.
;; A timestamp is rounded down to 100 us. Count only complete bins inside
;; a worker interval. This is elapsed overlap, including any preemption.
(local p (require :host.probe))
(fn activity [id tiles reports]
  (local owners {})
  (each [_ [index _ worker] (ipairs tiles)] (tset owners index worker))
  (local result {: id})
  (each [name x (pairs reports)]
    (local events {})
    (local lanes {})
    (var sum 0)
    (assert (= (length x.trace) x.tiles))
    (each [_ [index lane low high] (ipairs x.trace)]
      (assert (and (= (. owners index) (.. name lane)) (<= (or (. lanes lane) 0) low)
                   (<= low high) (<= high (+ 1 (* 10000 x.time)))))
      (tset owners index nil)
      (tset lanes lane high)
      (local begin (+ 1 low))
      (when (< begin high)
        (set sum (+ sum (- high begin)))
        (tset events begin (+ (or (. events begin) 0) 1))
        (tset events high (- (or (. events high) 0) 1))))
    (local times (icollect [time (pairs events)] time))
    (table.sort times)
    (var (active peak) (values 0 0))
    (each [_ time (ipairs times)]
      (set active (+ active (. events time)))
      (set peak (math.max peak active)))
    (assert (and (= 0 active) (>= peak x.peak)))
    (local mean (/ sum (* x.time 10000)))
    (p.printf "  %s peak %d, average %.2f overlapping worker lifetimes, %.3fs charged, %.3fs in Station exchanges"
              name peak mean x.charge x.waiting)
    ;; Spans start after "before" completions. Later records may arrive
    ;; in any lane order, so intersect all remaining tile lifetimes. Ignore partial bins at both boundaries.
    (local spans (or x.spans []))
    (var (overlap packets last) (values 0 0 0))
    (each [_ [before lo hi] (ipairs spans)]
      (assert (and (<= 1 before (- x.tiles 1)) (<= last lo hi (+ 1 (* 10000 x.time)))))
      (set last hi)
      (local intervals [])
      (for [i (+ 1 before) x.tiles]
        (local [_ _ start finish] (. x.trace i))
        (local left (+ 1 (math.max lo start)))
        (local right (math.min hi finish))
        (when (< left right) (table.insert intervals [left right])))
      (table.sort intervals (fn [a b] (< (. a 1) (. b 1))))
      (var end-bin lo)
      (when (> (length intervals) 0) (set packets (+ packets 1)))
      (each [_ [left right] (ipairs intervals)]
        (set overlap (+ overlap (math.max 0 (- right (math.max end-bin left)))))
        (set end-bin (math.max end-bin right))))
    (local hidden (/ overlap 10000))
    (assert (<= hidden x.waiting))
    (when x.spans
      (p.printf "  %s %.4fs of paint exchanges overlapped rendering (%d packets, %d total paint packets)"
                name hidden packets x.batches))
    (tset result name {:projection x.projection :merges x.merges : hidden : packets : spans :batches x.batches : peak : mean :seconds x.time :charge x.charge :waiting x.waiting :trace x.trace}))
  (assert (not (next owners)))
  result)
activity
