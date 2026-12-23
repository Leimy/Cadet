;; Run with CADET_ACCEL=hvf ./spaces/repl.sh --fresh native/parallel.fnl
;; Each ELF reads units, spends time in user mode, then reads rate.
(local mode (or (os.getenv :CADET_ACCEL) :hvf))
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.fork :main :quote)
(cadet.fork :main :estimate)
(cadet.put :estimate :rate 8)
(cadet.new :long)
(cadet.new :short)
(cadet.executable :long :aarch64 "build/native/long.elf")
(cadet.executable :short :aarch64 "build/native/short.elf")
(cadet.bind :a :work :quote)
(cadet.bind :a :program :long)
(cadet.bind :b :work :estimate)
(cadet.bind :b :program :short)
(cadet.deposit :red 1500 :start)
(cadet.deposit :blue 1500 :start)
(local guest (cadet.connect mode :native))
(assert (= (cadet.cpus) guest.cpus))
(fn submit [actor sponsor ms ref]
  (local t (cadet.spawn actor sponsor ms ref))
  (assert (= :admitted t.status))
  t)
(fn receive [ref sponsor ms]
  (local r (cadet.collect ref))
  (var ticks 0)
  (each [_ s (ipairs r.slices)]
    (set ticks (+ ticks (- s.finished s.started))))
  (assert (and (= ref r.request) (= sponsor r.sponsor) (= guest.frequency r.frequency)
               (= (+ r.spent r.returned) (// (* ms guest.frequency) 1000))
               (<= ticks (- r.finished r.started))
               (= r.spent (math.min ticks (+ r.spent r.returned)))))
  (print ref "cpu" r.cpu "ASID" r.asid "start" r.started "end" r.finished
         "charged ns" r.charge_ns r.status r.value)
  r)
(fn overlap [x y]
  (assert (and (= x.boot y.boot) (not= x.asid y.asid)))
  (var ticks 0)
  (each [_ a (ipairs x.slices)]
    (each [_ b (ipairs y.slices)]
      (local dt (- (math.min a.finished b.finished) (math.max a.started b.started)))
      (when (> dt 0)
        (assert (not= a.cpu b.cpu))
        (set ticks (+ ticks dt)))))
  (assert (> ticks 0) "guest execution intervals did not overlap")
  (print "overlap (ms)" (/ (* 1000 ticks) guest.frequency)))
(fn check [name amount]
  (local b (cadet.balance name))
  (assert (and (= amount b.spent) (= 0 b.held) (= b.funded (+ b.spent b.available)))))

(submit :a :red 250 :first)
(submit :b :blue 125 :second)
(assert (not (pcall cadet.collect))) ; no ambiguous implicit wait
(local y (receive :second :blue 125))
(local x (receive :first :red 250))
(overlap x y)
(assert (and (= 42 x.value (cadet.get :quote :total))
             (= 56 y.value (cadet.get :estimate :total))
             (= nil (cadet.get :main :total))))
(assert (= :already (. (cadet.collect :second) :status)))
(check :red x.charge_ns)
(check :blue y.charge_ns)
(print "PASS two concurrent clerks, reverse collection and independent ledger debits")

;; A deadline on one CPU cannot stop or bill its peer.
(submit :a :red 250 :longer)
(submit :b :blue 5 :tiny)
(local tiny (receive :tiny :blue 5))
(local longer (receive :longer :red 250))
(overlap longer tiny)
(assert (and (= :exhausted tiny.status) (= 5000000 tiny.charge_ns)
             (= 0 tiny.returned) (= 56 (cadet.get :estimate :total))
             (= 42 longer.value)))
(local cpus {})
(each [_ r (ipairs [x y tiny longer])]
  (each [_ s (ipairs r.slices)] (tset cpus s.cpu true)))
;; Four independent submissions. This mode pins each clerk to its
;; starting CPU. The timer sweep in reopen-pair visits every CPU.
(for [i 1 4] (assert (. cpus (% i guest.cpus))))
(check :red (+ longer.charge_ns x.charge_ns))
(check :blue (+ tiny.charge_ns y.charge_ns))
(print "PASS clerk placement across four queues on" guest.cpus "CPUs, independent timer exhaustion")

;; Admit a third job before collecting the first two. A later edit invalidates
;; only the publication whose saved read set includes that record.
(submit :a :red 250 :stale)
(submit :b :blue 125 :valid)
(cadet.put :quote :rate 9)
(submit :b :blue 125 :rival)
(local stale (receive :stale :red 250))
(local valid (receive :valid :blue 125))
(local rival (receive :rival :blue 125))
(assert (and (= :stale stale.status rival.status) (= 56 valid.value)
             (= 42 (cadet.get :quote :total))))
(check :red (+ x.charge_ns longer.charge_ns stale.charge_ns))
(check :blue (+ y.charge_ns tiny.charge_ns valid.charge_ns rival.charge_ns))
(print "PASS three uncollected requests, stale input and competing output refused")
;; The check harness reopens this same collection from another process.
(when (os.getenv :CADET_REOPEN_PAIR)
  (cadet.bind :b :program :long)
  (submit :a :red 250 :depart)
  (submit :b :blue 250 :return))
(cadet.disconnect)
