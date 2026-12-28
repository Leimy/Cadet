;; Runs in each worker guest. The only effects available to this function
;; are bounded Station exchanges, starting/joining a wave and reporting.
(fn [io]
  (local {: width : total : space : check : split : natural} io)
  (local peer (= width 32))
  (local name (if peer "peer" "local"))
  (local count 240)
  (local step (if peer -1 1))
  (var cursor (if peer count 1))
  ;; This benchmark starts from a frozen, freshly seeded Space. Verify
  ;; every input in the guest before the timed boundary.
  (var last 0)
  (while (< last count)
    (local rows (split (io.query (.. "read " (if (= last 0) 0 count) " " last)) ";"))
    (check (and (> (length rows) 1) (= (. rows 1) (.. space " " count))))
    (for [i 2 (length rows)]
      (local row (split (. rows i) " "))
      (set last (+ last 1))
      (check (and (= (natural (. row 1)) last)
                  (= (. row 2) (.. "tuple-" last))
                  (= (. row 3) (.. "seed-" last))
                  (= (. row 4) (.. "stile_i" (- last 1)))))))
  (check (= last count))

  (fn batch [op rows]
    (var body (.. "batch " space " " op " "))
    (for [i 1 (length rows)]
      (set body (.. body (if (= i 1) "" ";") (. rows i))))
    (local reply (split (io.query body) ";"))
    (check (= (length reply) (length rows)))
    reply)

  (var searching true)
  (fn take []
    (local rows [])
    (local first cursor)
    (for [i 1 width]
      (when (and searching (<= 1 cursor count))
        ;; Seed revision equals key number, verified by the snapshot.
        (tset rows i (.. cursor "," cursor "," name i))
        (set cursor (+ cursor step))))
    (local jobs {:tiles [] :revs []})
    (when (> (length rows) 0)
      (local reply (batch :take rows))
      (for [i 1 (length reply)]
        (local r (split (. reply i) " "))
        (if (= :stored (. r 1))
            (do (check searching)
                (tset jobs.tiles i (+ (- first 1) (* step (- i 1))))
                (tset jobs.revs i (natural (. r 2))))
            (do (check (or (= :closed (. r 1)) (= :stale (. r 1))))
                (set searching false)))))
    jobs)

  (fn publish [jobs]
    (local rows [])
    (for [i 1 (length jobs.tiles)]
      (local tile (. jobs.tiles i))
      (tset rows i (.. (+ tile 1) "," (. jobs.revs i) "," name i
                       ",sresult_i" tile "_i" (. jobs.sums i))))
    (local reply (batch :finish rows))
    (for [i 1 (length reply)]
      (local r (split (. reply i) " "))
      (check (and (= :stored (. r 1)) (> (natural (. r 2)) (. jobs.revs i))))))

  (io.ready)
  (var wave (take))
  (var previous nil)
  (while (> (length wave.tiles) 0)
    (io.launch wave.tiles)
    (when previous (publish previous))
    (local pending (take))
    (set wave.sums (io.join))
    (set previous wave)
    (set wave pending))
  (publish previous)
  (io.done)

  ;; Matched fixed-assignment control. Keep the results in this actor
  ;; until the timer has stopped, then return them for independent checks.
  (local sums [])
  (for [base (if peer 8 0) (- count 1) total]
    (local tiles [])
    (for [i 1 width] (tset tiles i (+ base i -1)))
    (io.launch tiles)
    (local results (io.join))
    (for [i 1 width] (tset sums (+ 1 (length sums)) (. results i))))
  (io.report sums))
