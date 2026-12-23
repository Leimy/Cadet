;; Each phase is a different REPL process with the same collection.
(local dir (os.getenv :CADET_TEST))
(local phase (os.getenv :CADET_PHASE))
(local mode (os.getenv :CADET_ACCEL))
(fn save [file value]
  (local f (assert (io.open (.. dir "/" file) :w)))
  (f:write value)
  (f:close))
(fn connect [work]
  (cadet.bind :worker :work work)
  (cadet.bind :worker :program :clerk)
  (local boot (cadet.connect mode :native))
  (assert (and (= (cadet.cpus) boot.cpus) (= :aarch64 boot.arch)))
  (save "guest" boot.pid))
(fn launch [id]
  ;; Leave one network grant live across both explicit close and abrupt EOF.
  (cadet.deposit :uplink 50 id)
  (assert (= :funded (. (cadet.refuel :nic :uplink 50 id) :status)))
  (assert (= 50000000 (. (cadet.balance :uplink) :held)))
  (local t (cadet.spawn :worker :billing 250 id))
  (assert (and (= :admitted t.status) (= id t.request)))
  (assert (= 250000000 (. (cadet.balance :billing) :held))))

(if (= phase :leave)
    (do
      (save "root" (cadet.where))
      (cadet.new :clerk)
      (cadet.executable :clerk :aarch64 (.. dir "/slow.elf"))
      (cadet.put :main :units 7)
      (cadet.put :main :rate 6)
      (cadet.fork :main :quote)
      (cadet.fork :main :other)
      (connect :quote)
      (assert (= :unfunded (. (cadet.spawn :worker :billing 250 :invoice) :status)))
      (cadet.deposit :billing 250 :first)
      (launch :invoice)
      (cadet.disconnect))

    (= phase :monitor)
    (do
      (assert (= 6 (cadet.get :quote :rate)))
      (assert (= nil (cadet.get :quote :total)))
      (assert (= :held (. (cadet.collect :invoice) :status)))
      (print "PASS reopened the pinned fork while the job was still held"))

    (= phase :collect)
    (do
      (local list (cadet.jobs))
      (assert (and (= 1 (length list)) (= :invoice (. list 1 :request))
                   (= :quote (. list 1 :space)) (= :published (. list 1 :status))))
      (assert (= nil (cadet.get :quote :total)))
      (local before (cadet.balance :billing))
      (local r (cadet.collect :invoice))
      (assert (and (= :stored r.status) (= 42 r.value (cadet.get :quote :total))
                   (= before.spent r.charge_ns) (> (length r.slices) 1)
                   (>= (* 1000 (- r.finished r.started)) (* 150 r.frequency))
                   (= r.charge_ns (// (+ (* r.spent 1000000000) (- r.frequency 1)) r.frequency))))
      (assert (= nil (cadet.get :main :total)))
      (cadet.compact :quote)
      (local cursor (. (cadet.info :quote) :cursor))
      (assert (= :already (. (cadet.collect :invoice) :status)))
      (assert (= cursor (. (cadet.info :quote) :cursor)))
      (assert (= before.available (. (cadet.balance :billing) :available)))
      (print "PASS disconnected REPL, cold collection, single debit" r.charge_ns "ns"))

    (= phase :drop)
    (do
      (connect :other)
      (cadet.deposit :billing 250 :second)
      (launch :interrupted)
      (save "kill-test-repl" "ready")
      ;; The test harness terminates this disposable client, without cleanup.
      (while true nil))

    (= phase :edit)
    (do
      (assert (= nil (cadet.get :other :total)))
      (cadet.put :other :rate 8)
      (assert (= :stale (. (cadet.collect :interrupted) :status)))
      (assert (= nil (cadet.get :other :total)))
      (print "PASS abrupt REPL exit, paid receipt retained, changed fork refused"))

    (= phase :retry)
    (do
      (connect :other)
      (cadet.deposit :billing 250 :third)
      (launch :replay)
      (cadet.disconnect))

    (= phase :replay)
    (do
      (connect :other)
      (local paid (. (cadet.balance :billing) :spent))
      (assert (= :finished (. (cadet.spawn :worker :billing 250 :replay) :status)))
      (assert (= 56 (. (cadet.collect) :value)))
      (assert (= paid (. (cadet.balance :billing) :spent)))
      (cadet.remove :other :total)
      (cadet.compact :other)
      (assert (= :stale (. (cadet.collect :replay) :status)))
      (assert (= nil (cadet.get :other :total)))
      (cadet.disconnect)
      (print "PASS same ID across reconnect, no second execution or resurrection"))
    (error "unknown phase"))
