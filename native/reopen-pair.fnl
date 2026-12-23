;; The original REPL left two admitted grants with its storage worker.
(local red (cadet.balance :red))
(local blue (cadet.balance :blue))
(assert (= 0 red.held blue.held))
(local guest (cadet.connect (os.getenv :CADET_ACCEL) :native))
(assert (= :finished (. (cadet.spawn :b :blue 250 :return) :status)))
(assert (= :finished (. (cadet.spawn :a :red 250 :depart) :status)))
(local a (cadet.collect :depart))
(local b (cadet.collect :return))
(var parallel false)
(each [_ x (ipairs a.slices)]
  (each [_ y (ipairs b.slices)]
    (when (and (< x.started y.finished) (< y.started x.finished))
      (assert (not= x.cpu y.cpu))
      (set parallel true))))
(assert (and parallel (= 63 a.value) (= 56 b.value)
             (= a.boot b.boot) (not= a.asid b.asid)
             (< a.started b.finished) (< b.started a.finished)
             (= :already (. (cadet.collect :return) :status))
             (= red.spent (. (cadet.balance :red) :spent))
             (= blue.spent (. (cadet.balance :blue) :spent))))
(print "PASS detached pair, both receipts and intervals survived reboot, no second debit")

;; Prove the per-CPU interrupt actually interrupted a 190 ms clerk.
;; A charge capped at 3 ms alone could also be a very late voluntary reply.
(cadet.deposit :timers (* 3 guest.cpus) :sweep)
(local expired {})
(for [i 1 guest.cpus]
  (assert (= :admitted (. (cadet.spawn :a :timers 3) :status)))
  (local r (cadet.collect))
  (assert (and (= :exhausted r.status) (= 3000000 r.charge_ns)
               (< (- r.finished r.started) (// (* r.frequency 190) 1000))))
  (tset expired r.cpu true))
(for [cpu 0 (- guest.cpus 1)] (assert (. expired cpu)))
(assert (= (* 3000000 guest.cpus) (. (cadet.balance :timers) :spent)))
(cadet.disconnect)
(print "PASS all" guest.cpus "CPU timers cut short a 190 ms clerk on a 3 ms grant")
