;; A disposable receiver runs out of credit, recovers, then loses its guest.
(local h (require :host))
(local client (require :net.client))
(local t (require :display.harness))
(local s (require :host.stream))
(local opts ((require :net.options) {}))
(assert (not opts.host) "use only a disposable receiver")
(set opts.resident true)
(fn same [a b]
  (each [k v (pairs a)] (if (= (type v) :table) (same v (. b k)) (assert (= v (. b k)) k)))
  (each [k (pairs b)] (assert (not= nil (. a k)))))
(fn wait [read ready]
  (local deadline (+ (h.now) 5000000000))
  (var value (read))
  (while (not (ready value))
    (assert (< (h.now) deadline))
    (h.poll [] 10) (set value (read)))
  value)
(t.temporary (fn [home]
  (set opts.root home)
  (fn manage [action] (client.manage opts action))
  (fn launch [starve use]
    (local (proc report) (client.start opts starve))
    (with-open [owner proc]
      (assert (= :guest report.ledger.source))
      (use report)
      (if starve
          (do (owner:crash report.pid) (assert (not= 0 (owner:wait 10))))
          (client.finish opts owner))))
  (var live nil)
  (launch true (fn [cold]
    (each [_ value (pairs cold.remaining_ms)] (assert (= value 0)))
    (local reserve cold.bookkeeper)
    (assert (and (> reserve.remaining_ticks 0) (= reserve.recovery_grants 1)))
    (local interface (manage :refuel-interface))
    (assert (and (= 0 interface.remaining_ms.application)
                 (< interface.bookkeeper.remaining_ticks reserve.remaining_ticks)))
    (each [_ k (ipairs [:nic :ipv4 :udp])] (assert (> (. interface.remaining_ms k) 0)))
    (same interface.ledger.accounts.application cold.ledger.accounts.application)
    (client.attach opts (fn [peer]
      (t.session (t.dir (.. home "/client")) {:mode opts.accel :cpus 4 : peer} (fn [d _ edit]
        (edit "(c.deposit :client 400 :start)
(each [_ actor (ipairs [:nic :ipv4 :udp :application])]
  (assert (= :funded (. (c.refuel actor :client 100 actor) :status))))")
        (local data "one waiting packet")
        (assert (= "submitted 1" (d.network 14 (+ (length data) 65536) nil nil nil nil data)))
        (local parked (wait (fn [] (manage :status)) (fn [x] (= x.pending x.received 1))))
        (same parked.bookkeeper interface.bookkeeper)
        (assert (and (= 0 parked.frames) (string.match (d.network 15) "^blocked")))
        (set live (manage :refuel-service))
        (assert (and (= live.boot cold.boot) (= live.sqlite "3.55.0")
                     (< live.bookkeeper.remaining_ticks parked.bookkeeper.remaining_ticks)))
        (each [slot row (pairs live.ledger.accounts)]
          (assert (and (= 2 row.attempt) (= 250000000 row.held) (= row.spent (. cold.ledger.accounts slot :held)))))
        (local answer (wait (fn [] (d.network 15)) (fn [x] (x:find "^data "))))
        (assert (= (s.unhex (answer:sub 6)) (data:upper)))
        (peer.verify 1)))))
    (local retry (manage :refuel))
    (same retry.ledger live.ledger) (same retry.bookkeeper live.bookkeeper)
    (assert (and (= retry.frames 1) (= retry.pending 0)))
    (local (_ n) (h.info (.. home "/sponsors.raw")))
    (assert (= n 1048576))
    (print "PASS all four empty, reserved CPU resumed one packet, duplicate refuel and idle cost zero")))
  (var reboot nil)
  (launch false (fn [current]
    (set reboot current)
    (assert (and (= reboot.space live.space) (not= reboot.boot live.boot)))
    (each [slot row (pairs reboot.ledger.accounts)]
      (local before (. live.ledger.accounts slot))
      (assert (and (= row.attempt 3) (= row.forfeited before.held) (= row.spent before.spent)
                   (= row.funded (+ before.funded row.held)))))
    (print "PASS lost retirement receipts forfeited once, both volumes reopened")))
  (launch false (fn [clean]
    (each [slot row (pairs clean.ledger.accounts)]
      (local prev (. reboot.ledger.accounts slot))
      (local used (- row.spent prev.spent))
      (assert (and (= row.attempt 4) (= row.forfeited prev.forfeited) (< 0 used prev.held)
                   (= row.funded (+ prev.funded used)))))
    (print "PASS normal shutdown returned unused credit, next boot funded only the shortfall")))))
