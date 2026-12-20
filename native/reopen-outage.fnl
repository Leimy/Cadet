;; No guest running. The ledger and the work fork must still agree.
(each [_ i (ipairs [6 7 8 9 10])]
  (local ref (.. :case i))
  (local sponsor (.. :sponsor i))
  (local before (cadet.balance sponsor))
  (local r (cadet.collect ref))
  (assert (and r.recovery (= before.held 0)
               (= before.spent r.charge_ns (. (cadet.balance sponsor) :spent))))
  (if (= i 10)
      (assert (and (= r.status :exhausted) (= r.returned 0) (not (cadet.get ref :total))))
      (assert (and (= :already r.status) (= (* i 6) (cadet.get ref :total))))))
(print "PASS five durable fences, no repeated publication or debit on cold collection")
