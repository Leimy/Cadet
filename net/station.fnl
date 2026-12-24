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
(each [command (io.lines)]
  (local n (sample))
  (match command
    :sample (print :sample boot n.received n.frames n.nic_irqs n.actors.application.spent_ticks)
    :finish (do
              (c.disconnect)
              (each [_ payer (ipairs [:interface :service])]
                (local b (c.balance payer))
                (assert (and (= 0 b.held b.forfeited) (= b.funded (+ b.available b.spent)))))
              (print :closed boot n.received n.frames (. (c.balance :service) :spent)))
    _ (error "expected sample or finish")))
