;; A fresh, disposable Space. Leave the choice of outputs to the person
;; at the prompt.
(cadet.put :main :units 7)
(cadet.put :main :rate 6)
(cadet.put :main :total 0)
(cadet.put :main :note :draft)
(cadet.fork :main :trial)
(cadet.bind :worker :work :trial)
(cadet.run :worker :work
  (fn [s]
    (local total (* (s.get :units) (s.get :rate)))
    (s.put :total total)
    (s.put :double (* total 2))
    (s.put :note :computed)))
(cadet.remove :main :note)
(cadet.compact :main)
(print "Demo: worker/work -> trial. The parent deleted note and compacted.")
(print "Try these forms one at a time:")
(print "  (cadet.diff :trial)")
(print "  (cadet.merge :trial [:total :note])")
(print "  (cadet.show :main)")
(print "  (cadet.show :trial)")
(print "  (cadet.run :worker :work (fn [s] (+ 1 (s.get :double))))")
