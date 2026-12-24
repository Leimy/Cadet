;; Commands arrive on the host control pipe. Only the client has the
;; request text. The server answers using the ELF actors on the guest.
(io.stdout:setvbuf :no)
(local client (= (os.getenv :CADET_PAIR_ROLE) :client))
(local cpus (assert (tonumber (os.getenv :CADET_CPUS))))
(local profile (or (os.getenv :CADET_PAIR_PROFILE) :native))
(local initial-kernel (= profile :network))
(local vm (cadet.connect (os.getenv :CADET_ACCEL) profile cpus))
(local boot (. (cadet.network) :boot))
(var alarms 0)
(fn sample []
  (local n (cadet.network))
  (assert (and (= boot n.boot) (= vm.pid n.pid) (= cpus n.cpus)))
  (if initial-kernel
      (assert (and (= :initial vm.kernel n.kernel) (= cpus (length n.worker_turns))))
      (assert (and (= alarms n.timed_waits) (= cpus (length n.ipis)))))
  n)
(local payer (if client :caller :web))
(local initial (if client 150 1))
(cadet.deposit :interface 600 :first)
(each [_ k (ipairs [:nic :ipv4 :udp])]
  (assert (= :funded (. (cadet.refuel k :interface 200 k) :status))))
(cadet.deposit payer initial :first)
(assert (= :funded (. (cadet.refuel :application payer initial :first) :status)))
(local first (sample))
(assert (and (= cpus vm.cpus) (= 0 first.received first.frames)))
(each [_ g (pairs first.actors)] (assert (= :active g.status)))
(print :ready boot vm.pid vm.cpus vm.frequency)

;; Optional extra stop before the application gets the first request.
;; One tick admits one real dispatcher scan for the NIC, then IP must wait.
(var configured nil)
(fn limit []
  (assert (not client))
  (set configured (cadet.system-budget {:period-ms 2000 :service-us 50000
                                        :reserve-us 5000 :initial-ticks 1}))
  (assert (and (= configured.status :configured) (= configured.boot boot)))
  (print :limited configured.remaining_ticks configured.reserve_ticks))
(fn recover []
  (var s (cadet.system-budget))
  (for [i 1 30 1 &until (and s.exhausted (> s.waiting_mask 0))]
    (os.execute "sleep 0.01")
    (set s (cadet.system-budget)))
  (assert (and s.exhausted (> s.waiting_mask 0) (> s.timed_waits 0)
               (= 1 (- s.turns configured.turns) (- s.spent_ticks configured.spent_ticks))
               (= :system-blocked (. (cadet.network) :status))))
  (local out (cadet.refuel-system s))
  (assert (and (= :refueled out.status) (= 1 out.refuels) (= boot out.boot)
               (= out.epoch configured.epoch) (< out.at configured.next_refill)
               (> out.reserve_spent_ticks s.reserve_spent_ticks)))
  (assert (= :duplicate (. (cadet.refuel-system s) :status)))
  (set alarms (. (cadet.system-budget) :timed_waits))
  (print :recovered s.remaining_ticks :waiting-mask s.waiting_mask
         :reserve-ticks (- out.reserve_spent_ticks s.reserve_spent_ticks) :alarms alarms))

(fn wait-for [test]
  (var n (sample))
  (for [i 1 150 1 &until (test n)]
    (os.execute "sleep 0.02")
    (set n (sample)))
  (assert (test n) "timed out waiting for guest progress")
  n)
(fn quiet []
  (local a (sample))
  (assert (os.execute "sleep 0.30"))
  (local b (sample))
  (assert (and (= a.nic_irqs b.nic_irqs)
               (= a.frames b.frames) (= a.received b.received)))
  (each [k ticks (pairs a.remaining_ticks)] (assert (= ticks (. b.remaining_ticks k))))
  (if initial-kernel
      (do
        (each [i total (ipairs a.worker_turns)] (assert (= total (. b.worker_turns i))))
        (print :quiet :unchanged-grants :unchanged-turns b.frames b.pending))
      (do
        (assert (> b.quiet_us 200000))
        (each [i total (ipairs a.ipis)] (assert (= total (. b.ipis i))))
        (print :quiet b.quiet_us b.timed_waits b.frames b.pending))))
(fn clerk []
  (cadet.clerk)
  (cadet.put :main :units 7)
  (cadet.put :main :rate 6)
  (cadet.fork :main :quote)
  (cadet.bind :worker :program :clerk)
  (cadet.bind :worker :work :quote)
  ;; One rotation proves every dispatcher can wake and run real work,
  ;; including targets in the second and third GIC affinity groups.
  (cadet.deposit :billing 150 :first)
  (var charged 0)
  (for [i 1 cpus]
    ;; The experiment's Space journal holds eight events per generation.
    (when (and (> i 1) (= 0 (% (- i 1) 8))) (cadet.compact :quote))
    (local ref (.. "invoice-" i))
    (assert (= :admitted (. (cadet.spawn :worker :billing 50 ref) :status)))
    (local receipt (cadet.collect ref))
    (assert (and (= boot receipt.boot) (= cpus receipt.cpus) (= 42 receipt.value)
                 (= (% i cpus) receipt.cpu))
            (.. ref " returned " receipt.status " on CPU " (tostring receipt.cpu)))
    (set charged (+ charged receipt.charge_ns)))
  (assert (= charged (. (cadet.balance :billing) :spent)))
  (local n (sample))
  (for [i 2 cpus] (assert (> (. n.ipis i) 0) "missing remote CPU wakeup"))
  (print :clerk 42 charged :cpus cpus))

(var expected nil)
(fn send [port body]
  (assert (and client (= expected nil)))
  (local r (cadet.udp port body))
  (assert (and (= :pending r.status) r.pending))
  (set expected (if (= port 7001) (string.upper body) body))
  (print :sent port (length body)))
(fn stalled []
  (assert (not client))
  (local n (wait-for (fn [s] (= :exhausted s.actors.application.status))))
  (local b (cadet.balance :web))
  (assert (and (= 1 n.received) (= 0 n.frames) n.pending
               (= b.spent b.funded 1000000) (= 0 b.held b.available)))
  (assert (= :unfunded (. (cadet.refuel :application :web 150 :second) :status)))
  (assert (= :duplicate (. (cadet.refuel :application :web 1 :first) :status)))
  (print :exhausted n.received n.frames b.spent))
(fn waiting [completed]
  (local r (cadet.udp))
  (local s (sample))
  (assert (and client expected (= :pending r.status) r.pending
               (= completed s.frames s.received) (= :active s.actors.application.status)))
  (assert (= :pending (. (cadet.udp 7000 "cannot replace a pending request") :status)))
  (print :pending s.received s.frames))
(fn discarded []
  (local s (sample))
  (assert (and (not client) (= 2 s.frames s.received) (not s.pending)
               (= :active s.actors.application.status)))
  (print :discarded s.received s.frames))
(fn renew []
  (assert (not client))
  (cadet.deposit :web 150 :again)
  (local r (cadet.refuel :application :web 150 :second))
  (assert (and (= :funded r.status) (= boot r.boot) (= :active r.current.status)))
  (local n (wait-for (fn [s] (= 1 s.frames))))
  (assert (and (= 1 n.received) (not n.pending)))
  (print :refueled n.received n.frames r.attempt))
(fn check-reply [count]
  (assert (and client expected))
  (local n (wait-for (fn [s] (= count s.frames))))
  (local r (cadet.udp))
  (assert (and (= count n.received) (= expected r) (= nil (cadet.udp))))
  (set expected nil)
  (print :collected count (length r) (if (= count 1) r :binary)))
(fn finish []
  (local s (wait-for (fn [n] (= n.frames 2))))
  (assert (and (= s.received 2) (= s.pending (not= nil expected)) (> s.nic_irqs 0)))
  (each [k g (pairs s.actors)]
    (assert (and (= :active g.status) (> g.spent_ticks 0)))
    (when (or client (not= k :application))
      (assert (< g.remaining_ticks (. first.remaining_ticks k)))))
  (cadet.disconnect)
  (each [_ k (ipairs (if initial-kernel [:interface payer] [:interface payer :billing]))]
    (local b (cadet.balance k))
    (assert (and (= b.funded (+ b.spent b.available)) (= 0 b.forfeited b.held) (> b.spent 0))))
  (print :closed boot s.frames s.nic_irqs (. (cadet.balance payer) :spent)))
(each [cmd (io.lines)]
  (match cmd
    :limit (limit)
    :recover (recover)
    :send (send 7001 (assert (os.getenv :CADET_PAIR_TEXT)))
    :echo (send 7000 (string.rep "a\0Z" 399))
    :stalled (stalled)
    :waiting (waiting 0)
    :drop (send 7000 "deliberately discarded")
    :discarded (discarded)
    :unanswered (waiting 2)
    :quiet (quiet)
    :clerk (clerk)
    :renew (renew)
    :collect (check-reply 1)
    :collect-echo (check-reply 2)
    :finish (finish)
    _ (error "unknown pair command")))
