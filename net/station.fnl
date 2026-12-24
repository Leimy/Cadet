;; This Station receives no application bytes or operations over SSH.
;; The NIC interrupt wakes the server. Its own sponsors pay for the work.
(io.stdout:setvbuf :no)
(local c cadet)
(local cpus (tonumber (os.getenv :CADET_CPUS)))
(local vm (c.connect (os.getenv :CADET_ACCEL) :network cpus))
(assert (and (= :initial vm.kernel) (. (c.station) :services :network)))
(local boot (. (c.network) :boot))
(c.deposit :interface 750 :start)
(c.deposit :service 250 :start)
(each [_ actor (ipairs [:nic :ipv4 :udp :application])]
  (local payer (if (= actor :application) :service :interface))
  (assert (= :funded (. (c.refuel actor payer 250 actor) :status))))
(fn sample []
  (local n (c.network))
  (assert (and (= n.boot boot) (= n.cpus cpus) (= n.pid vm.pid)))
  n)
(local first (sample))
(assert (= 0 first.frames first.received))
(print :ready boot vm.pid cpus)
;; Only the owner can renew exhausted grants. A client attaching to a
;; running receiver never makes a deposit. The prior attempt names a refill.
(fn renew [n]
  (each [_ a (ipairs [:nic :ipv4 :udp :application])]
    (local grant (. n.actors a))
    (when (= grant.status :exhausted)
      (local ref (.. "renew-" a "-" grant.attempt))
      (c.deposit grant.sponsor 250 ref)
      (assert (= :funded (. (c.refuel a grant.sponsor 250 ref) :status))))))
(fn report [n]
  (print :report boot n.received n.frames n.nic_irqs vm.frequency
         n.remaining_ticks.nic n.remaining_ticks.ipv4 n.remaining_ticks.udp
         n.remaining_ticks.application))
(each [command (io.lines)]
  (if (= "disk " (string.sub command 1 5))
    (print (storage_mailbox (string.sub command 6)))
    (let [n (sample)]
      (match command
        :status (report n)
        :refuel (do (renew n) (report (sample)))
        :sample (print :sample boot n.received n.frames n.nic_irqs n.actors.application.spent_ticks)
        :finish (do
                  (c.disconnect)
                  (each [_ payer (ipairs [:interface :service])]
                    (local b (c.balance payer))
                    (assert (and (= 0 b.held b.forfeited) (= b.funded (+ b.available b.spent)))))
                  (print :closed boot n.received n.frames (. (c.balance :service) :spent)))
        _ (error "expected sample or finish")))))
