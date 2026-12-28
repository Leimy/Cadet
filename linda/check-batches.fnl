;; Exercise the Station's real UDP adapter, including malformed requests
;; that a well-behaved batch client would refuse to send.
(assert (not (. arg 1)) "run without arguments for a private local Station")
(local f (require :net.fixture))
(local t (require :display.harness))
(local {: rpc} (require :net.rpc))
(fn fund [d]
  (t.edit d.root d "(local boot (. (c.network) :boot))
(c.deposit :uplink 400 boot)
(each [_ a (ipairs [:nic :ipv4 :udp :application])]
  (assert (= :funded (. (c.refuel a :uplink 100 (.. boot \"-\" a)) :status))))"))
(f.run (fn [root restart]
  (local sid (. (f.manage :status) :space))
  (local batch (.. "batch " sid " "))
  (local take (.. batch "take 1,1,peer1;2,2,peer2"))
  (local finish (.. batch "finish 1,3,peer1,sresult_i0_i17;2,4,peer2,sresult_i1_i23"))
  (f.clients root [:a] true (fn [[a]]
    (fund a)
    (assert (= "stored 1" (rpc a (.. "commit " sid " 0 0 tuple-1 0-0 seed1 stile_i0"))))
    (assert (= "stored 2" (rpc a (.. "commit " sid " 1 1 tuple-2 0-0 seed2 stile_i1"))))
    (each [_ tail (ipairs ["bad" "1,1,peer2" "2,2,none" "2,2,peer2;"])]
      (assert (= :invalid (rpc a (.. batch "take 1,1,peer1;" tail)))))
    (local rows (fcollect [i 1 33] (.. i "," i ",peer")))
    (assert (= :invalid (rpc a (.. batch "take " (table.concat rows ";")))))
    (assert (= 2 (. (f.manage :status) :cursor)))
    (assert (= "stored 3;stored 4" (rpc a take)))
    (assert (= "duplicate 3;duplicate 4" (rpc a take)))
    (assert (= "stored 5" (rpc a (.. batch "move 2,4,peer2,local2"))))
    (assert (= "stored 6;stale" (rpc a finish)))
    (print "PASS malformed and repeated keys roll back, winners commit beside stale rows")))
  (local old (f.manage :status))
  (local new (restart old))
  (assert (and (= 6 old.cursor new.cursor) (= sid new.space) (not= old.boot new.boot)))
  (f.clients root [:b] true (fn [[b]]
    (fund b)
    (assert (= "duplicate 6;stale" (rpc b finish)))
    (assert (= "conflict;stored 7"
               (rpc b (.. batch "finish 1,3,peer1,sresult_i0_i18;2,5,local2,sresult_i1_i23"))))
    (assert (= "duplicate 6;closed" (rpc b finish)))
    (assert (= 7 (. (f.manage :status) :cursor)))
    (print "PASS batch replay across reboot, changed result refused, displaced holder fenced")))))
