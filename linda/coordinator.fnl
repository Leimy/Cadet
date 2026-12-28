;; Runs in each worker guest. The only effects available to this function
;; are bounded Station exchanges, starting/collecting lanes and reporting.
(fn [io]
  (local {: width : total : space : check : split : natural} io)
  (local peer (or (= width 32) (and (= io.split_wave 5) (= total 40))))
  (local source-width (if peer 32 width))
  (local name (if peer "peer" "local"))
  (local count 240)
  (local image (>= io.split_wave 3))
  (local resume (= io.split_wave 5))
  (local child io.child)
  (var seed count)
  (local input (if image "srect_i" "stile_i"))
  ;; Give each CPU substantial work on initial dispatch. Later claims
  ;; scatter across the canvas. Keys always encode row-major positions.
  (local order [])
  (when image
    (for [pass 1 2]
      (for [i 0 239]
        (local pos (% (* i 97) count))
        (local central (and (<= 10 (% pos 20) 17) (<= 3 (// pos 20) 8)))
        (when (= central (= pass 1)) (tset order (+ 1 (length order)) (+ pos 1))))))
  (var rays false)
  (fn key [n]
    (if rays
        ;; Adjacent tickets sample the same rectangle on opposite sides.
        ;; Flip sides for the second assignment at either guest width.
        (let [pair (// (- n 1) 2)
              pos (% (+ 53 (* pair 37)) 120)
              side (% (+ n (// pair 4) (// pair 16)) 2)]
          (+ 1 (* (// pos 10) 20) (% pos 10) (* side 10)))
        image (. order (+ 1 (% (+ n 31) count))) n))
  (local step (if peer -1 1))
  (var cursor (if peer count 1))
  ;; This benchmark starts from a frozen, freshly seeded Space. Verify
  ;; every input in the guest before the timed boundary.
  (var last (if resume count 0))
  (while (< last count)
    (local rows (split (io.query (.. "read " (if (= last 0) 0 seed) " " last)) ";"))
    (when (and image (= last 0))
      (set seed (natural (. (split (. rows 1) " ") 2)))
      (check (<= 241 seed 281)))
    (check (and (> (length rows) 1) (= (. rows 1) (.. space " " seed))))
    (for [i 2 (length rows)]
      (local row (split (. rows i) " "))
      (set last (+ last 1))
      (check (and (= (natural (. row 1)) last)
                  (= (. row 2) (.. "tuple-" last))
                  (= (. row 3) (.. "seed-" last))
                  (= (. row 4) (.. input (- last 1)))))))
  (check (= last count))
  (when (and image (not resume))
    ;; The first 240 rows are tickets. Freeze the manifest and its ordered
    ;; sphere records at the same cut, before either guest starts claiming.
    (fn page [after]
      (local rows (split (io.query (.. "read " seed " " after)) ";"))
      (check (and (> (length rows) 1) (= (. rows 1) (.. space " " seed))))
      rows)
    (var rows (page count))
    (local layout (split (. rows 2) "_"))
    (set rays (= (. layout 1) "241 image layout rays"))
    (check (and (or rays (= (. layout 1) "241 image layout mandelbrot"))
                (= (. layout 2) "640") (= (. layout 3) "480") (= (. layout 4) "32")
                (= (. layout 5) "40") (= (. layout 6) :row)
                (if rays (and (= (. layout 7) :orbit62) (= (length layout) 14) (= (. layout 14) :pages))
                    (and (= seed 241) (= (. layout 7) :ocean62)
                         (or (= (length layout) 7) (= (length layout) 10))))))
    (if rays
        (let [a (natural (. layout 12)) b (natural (. layout 13))
              left [(natural (. layout 8)) (natural (. layout 9))]
              right [(natural (. layout 10)) (natural (. layout 11))]]
          (check (and (<= a 256) (<= b 256) (= seed (+ 241 (// (+ a b 12) 13)))))
          (var n 0)
          (var after 241)
          (var start 3)
          (while (< after seed)
            (for [i start (length rows)]
              (local row (split (. rows i) " "))
              (set after (+ after 1))
              (local part (- after 241))
              (check (and (= (length row) 4) (= (. row 1) (.. "" after))
                          (= (. row 2) (.. "objects-" part)) (= (. row 3) (.. "part-" part))))
              (local codes (split (. row 4) "_"))
              (check (= (length codes) (if (< after seed) 13 (- (+ a b) n))))
              (for [j 1 (length codes)]
                (local panel (if (< n a) left right))
                (tset panel (+ 1 (length panel)) (natural (. codes j)))
                (set n (+ n 1))))
            (when (< after seed) (set start 2) (set rows (page after))))
          (check (and (= after seed) (= n (+ a b))))
          (io.scene left)
          (io.scene right))
        (= (length layout) 10)
        (io.viewport [(natural (. layout 8)) (natural (. layout 9)) (natural (. layout 10))])))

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
        (tset rows i (.. (key cursor) "," (key cursor) "," name (if image "" i)))
        (set cursor (+ cursor step))))
    (local jobs {:tiles [] :revs []})
    (when (> (length rows) 0)
      (local reply (batch :take rows))
      (for [i 1 (length reply)]
        (local r (split (. reply i) " "))
        (if (= :stored (. r 1))
            (do (check searching)
                (tset jobs.tiles i (- (key (+ first (* step (- i 1)))) 1))
                (tset jobs.revs i (natural (. r 2))))
            (do (check (or (= :closed (. r 1)) (= :stale (. r 1))))
                (set searching false)))))
    jobs)

  (fn publish-sums [jobs first end-index]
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

  ;; A guest holds a projection of the parent image. Its keys are exactly
  ;; the granted tickets, pinned to their take/move revisions. The per-lane
  ;; projections contain at most one tile each. Only the guest can gather.
  (var (stored duplicates fenced) (values 0 0 0))
  (var (batches merges written sealed sent) (values 0 0 0 0 0))
  (when child
    (set sealed (io.project child space seed source-width resume))
    (check (and (<= 0 sealed 240) (or resume (= 0 sealed))))
    (when (not resume)
      (check (= :linked (io.query (.. "project " space " " child " " name " " seed)))))
    (set written sealed))
  (fn render [initial refill]
    (local revisions {})
    (local leaves {})
    (local queue [])
    (local second {})
    (local rows {})
    (local free (fcollect [i 1 64] i))
    (local header (.. "batch " space " gather "))
    (var (group part receipts) (values 0 0 []))
    (var (next serial active reserved) (values 1 0 0 0))
    (var more refill)
    (fn project [jobs]
      (local n (length jobs.tiles))
      (when (< n width) (set more false))
      (for [i 1 n]
        (local tile (. jobs.tiles i))
        (check (not (. revisions tile)))
        (tset revisions tile (. jobs.revs i))
        ;; Give every lane an initial view of both panels, with no
        ;; synchronization between the first and second assignments.
        (if (and rays (= reserved 1))
            (tset second i tile)
            (tset queue (+ 1 (length queue)) tile)))
      (set reserved (+ reserved 1)))
    (fn fill []
      (local work [])
      (for [lane 1 width]
        (when (not (. leaves lane))
          (local tile (or (. second lane) (. queue next)))
          (when tile
            (if (. second lane) (tset second lane nil) (set next (+ next 1)))
            (tset leaves lane tile)
            (tset work (+ 1 (length work)) (+ (* lane 256) tile))
            (set active (+ active 1)))))
      (when (> (length work) 0) (io.launch work)))
    (fn pending [] (- 64 (length free)))
    (fn harvest []
      (local poll (>= (pending) (if child 1 4)))
      (local ready (io.join free poll))
      (check (and (<= (length ready) active) (<= (length ready) (length free))
                  (or poll (> (length ready) 0))))
      (for [i 1 (length ready)]
        (local v (. ready i))
        (local lane (% (// v 256) 64))
        (local tile (% v 256))
        (local slot (. free (if child (+ (- (length free) i) 1) (length free))))
        (check (and (= tile (. leaves lane)) (not (. rows slot))))
        (local base (. revisions tile))
        (tset leaves lane nil)
        (set active (- active 1))
        (set serial (+ serial 1))
        (if child
            (do (io.append slot tile lane base)
                (set written (+ written 1)))
            (let [prefix (.. (+ tile 1) "," base "," name lane ",")]
              (tset free (length free) nil)
              (tset rows slot [prefix slot base (+ (length prefix) (// v 16384)) serial])))))
    ;; Only committed revisions can be projected back into the parent.
    ;; Keep at most 32 immutable merge rows, leaving 32 harvest slots.
    (fn prepare [tail]
      (when (and (> written sealed) (or tail (>= (- written sealed) 16)))
        (set sealed (io.seal))
        (check (= sealed written)))
      (when (and (= (pending) 0) (> sealed sent))
        (set group (+ sent 1))
        (set part 0)
        (set receipts [])
        (local limit (if (> sealed (+ sent 32)) (+ sent 32) sealed))
        (for [index group limit]
          (local slot (. free (length free)))
          (local (tile lane base size) (io.fetch slot index))
          (check (and (<= 0 tile 239) (<= 1 lane source-width) (> base 0) (<= 1 size 1280)))
          (local prefix (.. (+ tile 1) "," base "," name lane ","))
          (tset free (length free) nil)
          (tset rows slot [prefix slot base (+ (length prefix) size) index]))
        (set sent limit)))
    (fn gather []
      ;; Start with the oldest result to bound delay. Fill remaining space
      ;; with the largest complete rows that fit, regardless of worker.
      (local packet [])
      (set part (+ part 1))
      (local path (if child (.. "merge " space " " child " " name " " group " " part " ") ""))
      (var room (- 1435 (if child (+ (length path) 5) (length header))))
      (var choose true)
      (while (and choose (< (length packet) 32))
        (var best nil)
        (for [slot 1 64]
          (local row (. rows slot))
          (when (and row (<= (. row 4) room)
                     (or (not best) (if (= 0 (length packet))
                                        (< (. row 5) (. best 5))
                                        (> (. row 4) (. best 4)))))
            (set best row)))
        (if best
            (do (tset rows (. best 2) nil)
                (tset packet (+ 1 (length packet)) best)
                (set room (- room (. best 4) 1)))
            (set choose false)))
      (check (> (length packet) 0))
      (local final (or (not child) (= (length packet) (pending))))
      (local request (if child (.. path (if final "last " "more ")) header))
      (local (raw n) (io.query request packet (> active 0)))
      (check (= n (length packet)))
      (for [i 1 n]
        (tset receipts (+ (length receipts) 1) (. packet i 3))
        (tset free (+ 1 (length free)) (. packet i 2)))
      (if final
          (let [reply (split raw ";")]
            (check (= (length receipts) (length reply)))
            (for [i 1 (length receipts)]
              (local r (split (. reply i) " "))
              (check (or (and (or (= :stored (. r 1)) (= :duplicate (. r 1)))
                              (> (natural (. r 2)) (. receipts i)))
                         (and (or resume peer) (or (= :closed (. r 1)) (= :stale (. r 1))))))
              (if (= :stored (. r 1)) (set stored (+ stored 1))
                  (= :duplicate (. r 1)) (set duplicates (+ duplicates 1))
                  (set fenced (+ fenced 1))))
            (set receipts [])
            (set merges (+ merges 1)))
          (check (= raw :staged)))
      (set batches (+ batches 1)))
    (project initial)
    (fill)
    (while (or more (> active 0) (> (pending) 0) (< sent written))
      ;; A slow packet can backpressure this guest but no other lane
      ;; has to finish for an idle CPU to be dispatched.
      (when (and more (< (- (+ (length queue) 1) next) (// width 2)))
        (project (take))
        (fill))
      (when (and (> active 0) (< (pending) 64))
        (harvest)
        (fill))
      (when child (prepare (= active 0)))
      (when (or (>= (pending) (if child 1 4)) (and (= active 0) (> (pending) 0)))
        (gather)))
    (check (and (> next (length queue)) (= (pending) 0))))

  ;; This closed workload has one producer and one recovery authority.
  ;; After the searches meet, every key has been taken. With no moves
  ;; yet, the distance to 3 * count is exactly the unfinished count.
  (local terminal (+ seed (* 2 count)))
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
                    (when (and (> rev seed) (not= (. op 2) :finish))
                      (local key (natural (. (split (. row 2) "-") 2)))
                      (check (and (= (. op 2) :take) (<= 1 key count)
                                  (= (. row 4) (.. "sworking_" input (- key 1)))))
                      (tset held (+ (length held) 1) {: key : rev :owner (. op 5)}))))))))
    (when valid
      (check (and (= seed seen) (= terminal (+ cut (length held)))))
      held))

  (local moved [])
  (fn reclaim [held]
    (for [base 1 (length held) width]
      (local rows [])
      (for [i 1 width]
        (local job (. held (+ base i -1)))
        (when job
          (tset rows i (.. job.key "," job.rev "," job.owner "," name (if image "" i)))))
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
        (if image (render jobs false)
            (do (io.launch jobs.tiles)
                (set jobs.sums (io.join))
                (publish-sums jobs 1 (length jobs.tiles)))))))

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
  (if resume (render {:tiles [] :revs []} false)
      image (render (take) true)
      (do
        ;; Checksums retain the matched-wave and lost-peer experiments.
        (var wave (take))
        (var previous nil)
        (var number 0)
        (while (> (length wave.tiles) 0)
          (set number (+ number 1))
          (io.launch wave.tiles)
          (when previous (publish-sums previous 1 (length previous.tiles)))
          (local fault (and peer (> io.split_wave 0) (= number 2)))
          (local pending (if (and fault (= io.split_wave 1)) {:tiles []} (take)))
          (set wave.sums (io.join))
          (when fault
            (publish-sums wave 1 16)
            (publish-sums wave 17 32)
            (check false))
          (set previous wave)
          (set wave pending))
        (when previous (publish-sums previous 1 (length previous.tiles)))))
  (when (and (not resume) (not peer) (= total 40)) (recover))
  (when resume
    (check (and (= sealed (+ stored duplicates fenced)) (= 0 (length moved)))))
  (io.done moved batches merges stored duplicates fenced)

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
