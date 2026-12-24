;; A clean disconnect with no running clerk has already settled every grant.
(each [_ k (ipairs [:nic :ipv4 :udp :application])]
  (local b (cadet.balance k))
  (assert (and (= b.spent (cadet.get :main k)) (= 0 b.held b.forfeited)
               (= 101000000 b.funded (+ b.spent b.available)))))
(cadet.connect (or (os.getenv :CADET_ACCEL) :hvf) (or (os.getenv :CADET_NET_PROFILE) :native))
(assert (= :duplicate (. (cadet.refuel :nic :nic 1 :first) :status)))
(assert (= :unfunded (. (cadet.network) :actors :nic :status)))
(print "PASS cold ledger matches spent ticks and refunds, replay did not reissue a grant")

;; Leave the last actor exhausted. Shutdown must need no donated turn.
(cadet.deposit :all 601 :start)
(each [_ k (ipairs [:nic :ipv4 :udp])]
  (assert (= :funded (. (cadet.refuel k :all 200 k) :status))))
(cadet.refuel :application :all 1 :last)
(var blocked nil)
(for [i 1 5000 1 &until blocked]
  (local r (cadet.udp 7001 (string.rep "z" 1472)))
  (when (= :table (type r)) (set blocked r)))
(assert (= :application blocked.actor))
(cadet.disconnect)
(local b (cadet.balance :all))
(assert (and (= 0 b.held b.forfeited) (= b.funded (+ b.spent b.available)) (> b.spent 1000000)))
(print "PASS closed with exhausted actor, pending" blocked.pending "held ns" b.held)
