;; A second guest fills every pair plus the candidate slot. The original
;; clerk rides across CPUs while just one local primary is replaced.
;; Choose a queue the travelling clerk has time to reach after the swap.
(local target (if (> (cadet.cpus) 8) 3 1))
(if (= :launch (os.getenv :CADET_PHASE))
    (do
      (cadet.connect (os.getenv :CADET_ACCEL) :native)
      (cadet.deposit :shared 200 :both)
      (cadet.scheduler :forward :shared 100 20)
      (cadet.backup :stall :shared 100 5)
      (for [cpu 0 3]
        (local sponsor (.. :local cpu))
        (cadet.deposit sponsor 200 :both)
        (assert (= :installed (. (cadet.scheduler-on cpu :forward sponsor 100 20) :status)))
        (assert (= :standby (. (cadet.backup-on cpu :stall sponsor 100 5) :status))))
      (cadet.deposit :replacement 100 :one)
      (cadet.deposit :client 250 :one)
      (cadet.new :reverse)
      (cadet.executable :reverse :aarch64 "build/native/reverse.elf")
      (cadet.spawn :worker1 :client 250 :traveller)
      (local swap (cadet.scheduler-on target :reverse :replacement 100 20))
      (assert (and (= :installed swap.status) (= target swap.cpu) (= 1 swap.live) (> swap.previous 0)))
      (cadet.disconnect))
    (do
      (local r (cadet.collect :traveller))
      (assert (and (= :stored r.status) (= 77 r.value) (> r.migrations 0)))
      (local calls {})
      (each [_ s (ipairs r.slices)]
        (tset calls s.policy (+ 1 (or (. calls s.policy) 0))))
      (var count 0)
      (var switched false)
      (each [_ rec (ipairs (cadet.schedulers))]
        (when (= r.boot rec.boot)
          (set count (+ count 1))
          (assert (and (= :retired rec.status) (= 0 (. (cadet.balance rec.sponsor) :held))
                       (= (or (. calls rec.epoch) 0) rec.calls)))
          (when rec.backup (assert (= 0 rec.spent rec.calls)))
          (when (= rec.sponsor :replacement)
            (assert (and (= target rec.cpu) (> rec.calls 0) (< r.started rec.at r.finished)))
            (set switched true))
          (each [_ s (ipairs r.slices)]
            (when (= rec.epoch s.policy) (assert (if rec.cpu (= s.cpu rec.cpu) (>= s.cpu 4)))))))
      (assert (and (= 11 count) switched (= r.charge_ns (. (cadet.balance :client) :spent))))
      (print "PASS live CPU" target "replacement, migration, cold recovery and all eleven grants settled")))
