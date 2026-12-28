;; Three local Keel guests. Only the disposable Station's journal decides
;; whether a worker can act. Both workers start from exactly the same ticket.
(assert (not (. arg 1)) "run without arguments for a private local Station")
(local f (require :net.fixture))
(local t (require :display.harness))
(fn edit [d script]
  (t.edit d.root d (.. "(local linda (require :linda.tuples))\n" script)))

(fn fund [d]
  (edit d "(local boot (. (c.network) :boot))
(c.deposit :uplink 400 boot)
(each [_ a (ipairs [:nic :ipv4 :udp :application])]
  (assert (= :funded (. (c.refuel a :uplink 100 (.. boot \"-\" a)) :status))))"))

(f.run (fn [root restart]
  (local first (f.manage :status))
  (assert (= 0 first.cursor))
  (f.clients root [:a :b] true (fn [clients]
    (local [a b] clients)
    (each [_ d (ipairs clients)] (fund d))
    (edit a "(c.fork :shared :orders)
(local s (linda.open c :orders))
(local k (s.out [:pick :east 35]))
(assert (= \"stored 1\" (. (c.merge :orders [k]) k)))")
    (each [_ d (ipairs clients)]
      (edit d "(c.fork :shared :try)
(local t (linda.open c :try))
(assert (t.rdp [:pick :east 35]))
(assert (= 1 (. (c.info :try) :forkedAt)))"))
    (print "PASS both guests read the same pick ticket at revision 1")
    (edit a "(local t (linda.open c :try))
(local (ticket status) (t.claim [:pick t.any t.int]))
(assert (and ticket (= status \"stored 2\")))
(local [_ depot units] ticket)
(local k (t.out [:packed depot units (math.ceil (/ units 10))]))
(assert (= \"stored 3\" (. (c.merge :try [k]) k)))")
    (edit b "(local t (linda.open c :try))
(local (ticket status) (t.claim [:pick t.any t.int]))
(assert (and (not ticket) (= status :already)))
(local s (linda.open c :shared))
(assert (not (s.rdp [:pick s.any s.int])))
(assert (s.rdp [:packed :east 35 4]))")
    (print "PASS one removal, one packing result, stale claimant refused")
    (each [_ d (ipairs clients)]
      (d.peer.verify (. (d.peer.counts) :tx 1)))))
  (local saved (f.manage :status))
  (assert (= 3 saved.cursor))
  (local after (restart saved))
  (assert (and (= saved.space after.space) (not= saved.boot after.boot) (= 3 after.cursor)))
  (f.clients root [:a] true (fn [[d]]
    (fund d)
    (edit d "(local t (linda.open c :shared))
(assert (t.rdp [:packed :east 35 4]))
(assert (not (t.rdp [:pick t.any t.int])))")
    (print "PASS Station reboot preserved the result and the removal")))))
