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

  (fn publish [jobs first end-index]
    (local rows [])
    (for [i first end-index]
      (local tile (. jobs.tiles i))
      (tset rows (+ 1 (- i first)) (.. (+ tile 1) "," (. jobs.revs i) "," name (if jobs.lanes (. jobs.lanes i) i)
                                      ",sresult_i" tile "_i" (. jobs.sums i))))
    (local reply (batch :finish rows))
    (for [i 1 (length reply)]
      (local r (split (. reply i) " "))
      ;; A late peer can lose its claim even when it did all the work.
      (check (or (and (= :stored (. r 1))
                      (> (natural (. r 2)) (. jobs.revs (+ first i -1))))
                 (and peer (or (= :closed (. r 1)) (= :stale (. r 1))))))))

  ;; This closed workload has one producer and one recovery authority.
  ;; After the searches meet, every key has been taken. With no moves
  ;; yet, the distance to 3 * count is exactly the unfinished count.
  (local terminal (* 3 count))
  (fn head []
    (local header (split (. (split (io.query "read 0 0") ";") 1) " "))
    (check (= (. header 1) space))
    (natural (. header 2)))

  (fn abandoned [cut]
    (local held [])
    (var after 0)
    (var seen 0)
    (var valid true)
    (while (and valid (< after cut))
      (local raw (io.query (.. "read " cut " " after)))
      (if (= raw :retry)
          (set valid false)
          (let [rows (split raw ";")]
            (if (not= (. rows 1) (.. space " " cut))
                (set valid false)
                (do
                  (check (> (length rows) 1))
                  (for [i 2 (length rows)]
                    (local row (split (. rows i) " "))
                    (local rev (natural (. row 1)))
                    (check (< after rev (+ cut 1)))
                    (set after rev)
                    (set seen (+ seen 1))
                    (local op (split (. row 3) "-"))
                    (when (not= (. op 2) :finish)
                      (local key (natural (. (split (. row 2) "-") 2)))
                      (check (and (= (. op 2) :take) (<= 1 key count)
                                  (= (. row 4) (.. "sworking_stile_i" (- key 1)))))
                      (tset held (+ (length held) 1) {: key : rev :owner (. op 5)}))))))))
    (when valid
      (check (and (= count seen) (= terminal (+ cut (length held)))))
      held))

  (local moved [])
  (fn reclaim [held]
    (for [base 1 (length held) width]
      (local rows [])
      (for [i 1 width]
        (local job (. held (+ base i -1)))
        (when job
          (tset rows i (.. job.key "," job.rev "," job.owner "," name i))))
      (local receipts (batch :move rows))
      (local jobs {:tiles [] :revs [] :lanes []})
      (for [i 1 (length receipts)]
        (local job (. held (+ base i -1)))
        (local r (split (. receipts i) " "))
        (if (= :stored (. r 1))
            (do
              (check (> (natural (. r 2)) job.rev))
              (tset moved (+ (length moved) 1) job.key)
              (tset jobs.tiles (+ (length jobs.tiles) 1) (- job.key 1))
              (tset jobs.revs (+ (length jobs.revs) 1) (natural (. r 2)))
              (tset jobs.lanes (length jobs.tiles) i))
            ;; The only competing transition is a peer finish.
            (check (= :closed (. r 1)))))
      (when (> (length jobs.tiles) 0)
        (io.launch jobs.tiles)
        (set jobs.sums (io.join))
        (publish jobs 1 (length jobs.tiles)))))

  (fn recover []
    (var cut (head))
    (local delays [25 75 150 500])
    (var pass 1)
    (while (< cut terminal)
      (io.sleep_ms (. delays pass))
      (local current (head))
      (if (not= current cut) (set pass 1)
          (< pass (length delays)) (set pass (+ pass 1))
          (do
            ;; Only a stable 750 ms observation permits a proposal.
            ;; A changing snapshot is discarded before any moves.
            (local held (abandoned cut))
            (when held (reclaim held))
            (set pass 1)))
      (set cut (if (and (= current cut) (= pass 1)) (head) current)))
    (check (= cut (+ terminal (length moved)))))

  (io.ready)
  (var wave (take))
  (var previous nil)
  (var number 0)
  (while (> (length wave.tiles) 0)
    (set number (+ number 1))
    (io.launch wave.tiles)
    (when previous (publish previous 1 (length previous.tiles)))
    ;; Only the fault-injected peer splits wave two. Its last datagram
    ;; will be held by the relay before the test destroys that guest.
    (local fault (and peer (> io.split_wave 0) (= number 2)))
    (local pending (if (and fault (= io.split_wave 1)) {:tiles []} (take)))
    (set wave.sums (io.join))
    (when fault
      (publish wave 1 16)
      (publish wave 17 32)
      (check false))
    (set previous wave)
    (set wave pending))
  (when previous (publish previous 1 (length previous.tiles)))
  (when (and (not peer) (= total 40)) (recover))
  (io.done moved)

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
