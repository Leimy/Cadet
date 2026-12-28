;; Two independent clients search the same frozen set from opposite ends.
;; Only a successful conditional reservation at the Station releases work.
(local h (require :host))
(local s (require :host.stream))
(local carrier (require :net.carrier))
(local guest (require :linda.farm-guest))
(local linda (require :linda.tuples))
(local records (dofile "spaces/records.lua"))
(local mount (assert (loadfile "spaces/shared.lua")))
(local count 240)
(io.stdin:setvbuf :no)
(fn command [word] (assert (= word (io.read :l)) (.. "expected " word)))
(fn run [cfg request wave policy]
  (local c {})
  (var (submit waited receive-time requests) (values 0 0 0 0))
  (var cut nil)
  (fn exchange [port data]
    (assert (and (= port 7002) (= "CS1 " (data:sub 1 4))))
    (local (reply before duration after) (request data cut))
    (set submit (+ submit before))
    (set waited (+ waited duration))
    (set receive-time (+ receive-time after))
    (set requests (+ requests 1))
    reply)
  (fn id [] (.. "req-" (s.hex (h.key))))
  (local parent (mount c exchange records (fn [row] row.value) (fn [] false) id (fn [] :user)))
  (local pool (linda.open c :shared))
  (local peer (= cfg.name :peer))
  (when (not peer)
    (local root (parent.load))
    (assert (and (= root.id cfg.space) (= 0 root.n)))
    (for [i 1 count]
      (local result (parent.commit root root (.. "tuple-" i)
                                   {:fork (.. (if cfg.image "srect_i" "stile_i") (- i 1)) :id (.. "seed-" i)}))
      (assert (= result (.. "stored " i)) result)
      (set root.n i))
    (when cfg.image
      (assert (= "stored 241" (parent.commit root root :image
        {:fork cfg.layout :id :layout})))
      (set root.n 241)
      (each [i data (ipairs (or cfg.pages []))]
        (assert (= (.. "stored " (+ 241 i))
                   (parent.commit root root (.. "objects-" i) {:fork data :id (.. "part-" i)})))
        (set root.n (+ 241 i)))))
  (fn reduce []
    (when (not peer)
      (command :reduce)
      (local results (pool.jobs))
      (local sums [])
      (local totals {:local 0 :peer 0})
      (local log [])
      (for [i 1 count]
        (local job (. results (.. "tuple-" i)))
        (local [kind index sum] job.tuple)
        (assert (and (= job.phase :done) (= kind :result) (= index (- i 1))
                     (= :integer (math.type sum)) (= job.space cfg.space)))
        (local node (assert (job.worker:match "^(%a+)%d+$")))
        (tset totals node (+ 1 (. totals node)))
        (table.insert log (if (= node :peer) (- job.revision) job.revision))
        (table.insert sums sum))
      (s.output {:state :checked : sums : totals : log})))
  (fn hosted []
    (local jobs (pool.jobs))
    (for [i 1 count]
      (local j (. jobs (.. "tuple-" i)))
      (assert (and (= j.space cfg.space) (= j.phase :ready) (= i j.revision)
                   (= :tile (. j.tuple 1)) (= (- i 1) (. j.tuple 2)))))
    (s.output {:state :ready})
    (command :go)
    (set (submit waited receive-time requests) (values 0 0 0 0))
    (local stats {:state :done :take 0 :finish 0 :compute 0 :charge 0 :guest 0 :waves 0 :peak 0
                  :tiles 0 :overlap 0 :moves 0})
    (var next (if peer count 1))
    (var searching true)
    (fn lane [i] (.. cfg.name i))
    (fn reserve []
      (local start (h.now))
      (local held [])
      (local proposals [])
      (for [i 1 cfg.width &until (or (not searching) (not (<= 1 next count)))]
        (table.insert proposals [(. jobs (.. "tuple-" next)) (lane i)])
        (set next (+ next (if peer -1 1))))
      (fn accept [job status]
        (if job
            (do (assert (and searching (= status :stored)))
                (table.insert held job))
            (do (assert (or (= status :stale) (= status :closed)) status)
                ;; The other client owns the rest of this frozen range.
                (set searching false))))
      (when (> (length proposals) 0)
        (if cfg.scalar
            (each [_ [job worker] (ipairs proposals) &until (not searching)]
              (accept (pool.try-reserve job worker)))
            (each [_ r (ipairs (pool.batch :take proposals))] (accept r.job r.status))))
      (set stats.take (+ stats.take (- (h.now) start)))
      held)
    (fn publish [results]
      (local start (h.now))
      (if cfg.scalar
          (each [_ [job result] (ipairs results)]
            (local (done status) (pool.finish job result))
            (assert (and done (= :stored status)) status))
          (each [_ r (ipairs (pool.batch :finish results))]
            (assert (and r.job (= :stored r.status)) r.status)))
      (set stats.finish (+ stats.finish (- (h.now) start)))
      (set stats.tiles (+ stats.tiles (length results))))
    (fn compute [held ?during]
      (local indices (icollect [_ job (ipairs held)] (. job.tuple 2)))
      (local begin (h.now))
      (local (sums span bill latest earliest common) (wave indices ?during))
      (set stats.compute (+ stats.compute (- (h.now) begin)))
      (set stats.guest (+ stats.guest span))
      (set stats.charge (+ stats.charge bill))
      (set stats.overlap (+ stats.overlap common))
      (set stats.waves (+ stats.waves 1))
      (when (> earliest latest) (set stats.peak (math.max stats.peak (length held))))
      (when (= stats.waves 1)
        (s.output {:state :first : span : latest : earliest}))
      (icollect [i job (ipairs held)] [job [:result (. job.tuple 2) (. sums i)]]))
    (fn fail-halfway [results]
      ;; Split one reserved wave at a durable boundary. Let the second
      ;; datagram leave the guest NIC but withhold it from the Station.
      (assert (= 32 (length results)))
      (publish (fcollect [i 1 16] (. results i)))
      (set cut (fn []
        ;; The disconnect case loses the relay and control stream too.
        (when cfg.disconnect (os.exit 0))
        (s.output {:state :lost :published stats.tiles})
        (command :deliver)))
      (local late (pool.batch :finish (fcollect [i 17 32] (. results i))))
      (each [_ r (ipairs late)] (assert (= :stale r.status) r.status))
      (s.output {:state :fenced :rows (length late)}))
    (fn recover []
      ;; The controller reports only loss. Discover every abandoned
      ;; revision from a fresh snapshot, never from the crashed host.
      (s.output {:state :drained})
      (command :recover)
      (local proposals [])
      (each [_ job (pairs (pool.jobs))]
        (if (= job.phase :held)
            (do (assert (job.worker:match "^peer%d+$"))
                (table.insert proposals [job (lane (+ 1 (% (length proposals) cfg.width)))]))
            (assert (= job.phase :done))))
      (local moved [])
      (for [base 1 (length proposals) 32]
        (local group (fcollect [i base (math.min (length proposals) (+ base 31))] (. proposals i)))
        (each [_ r (ipairs (pool.batch :move group))]
          (assert (= :stored r.status) r.status)
          (table.insert moved r)))
      (set stats.moves (length moved))
      (s.output {:state :reclaimed :rows stats.moves})
      (command :resume)
      (for [base 1 stats.moves cfg.width]
        (local held (fcollect [i base (math.min stats.moves (+ base cfg.width -1))] (. moved i :job)))
        (publish (compute held))))
    (var held (reserve))
    (assert (= cfg.width (length held)))
    (s.output {:state :claimed})
    (command :fire)
    (var previous nil)
    (while (> (length held) 0)
      (local failing (and cfg.loss peer (= stats.waves 1)))
      (var pending [])
      (fn advance []
        (when previous (publish previous))
        (when (or cfg.disconnect (not failing)) (set pending (reserve))))
      (local results (compute held (and cfg.pipeline advance)))
      (if failing
          (do (set pending []) (fail-halfway results))
          cfg.pipeline (set previous results)
          (do (publish results) (set pending (reserve))))
      (set held pending))
    (if (and cfg.loss peer)
        (do (assert cut "crash point not reached") :lost)
        (do
          (when previous (publish previous))
          (when cfg.loss (recover))
          (assert (= stats.peak cfg.width) "no full overlapping wave")
          (set stats.submit submit)
          (set stats.waited waited)
          (set stats.collect receive-time)
          (set stats.requests requests)
          (s.output stats)
          (when (not cfg.loss)
            ;; Control run. Give each lane six stripes in the distributed case.
            ;; Same guest code and UART, no ticket traffic or shared publication.
            (command :control)
            (local control [])
            (local begin (if peer 8 0))
            (for [base begin (- count 1) cfg.total]
              (local indices (fcollect [i 0 (- cfg.width 1)] (+ base i)))
              (local sums (wave indices))
              (each [i sum (ipairs sums)] (table.insert control sum)))
            (s.output {:state :computed})
            (command :report)
            (s.output {:state :control :sums control}))
          (reduce))))
  (if policy
      (do
        (policy.run 3)
        (s.output {:state :ready})
        (command :go)
        (local report (policy.run 4))
        (if (= :lost report) :lost
            (do
              (s.output report)
              (when (and (not cfg.image) (= report.moves 0))
                (command :control)
                (policy.run 5)
                (s.output {:state :computed})
                (command :report)
                (s.output {:state :control :sums (policy.sums)}))
              (when (not cfg.image) (reduce)))))
      (hosted)))
(local [server client] (s.addresses))
(with-open [link (h.udp client)]
  (s.output {: server : client :port (link:port)})
  (local cfg (h.json (assert (io.read :l))))
  (local token (s.unhex cfg.token))
  (link:connect cfg.address cfg.port)
  (link:send (carrier.signed token :request :hello))
  (assert (and (link:ready 3000) (= :ready (carrier.verified token :reply (link:recv 128)))) "no UDP path")
  (guest cfg link token (fn [request wave policy] (run cfg request wave policy))))
