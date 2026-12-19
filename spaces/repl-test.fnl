(cadet.bind :worker :work :trial)
(local factor 3)
(print "REPL result" (cadet.run :worker :work (fn [s] (* factor (s.get :total)))))
