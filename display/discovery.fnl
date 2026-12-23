;; No animation ticks while this file runs. Only the two guest clients
;; can answer the inspection requests, even before the first picture.
(local c cadet)
(each [_ pair (ipairs [[:clock :watch] [:simulation :lab]])]
  (local [actor surface] pair)
  (c.surface surface)
  (c.bind actor :surface surface)
  (c.present actor))
(each [_ actor (ipairs [:display :clock :simulation])]
  (c.deposit actor 100 :initial)
  (assert (= :funded (. (c.refuel actor actor 50 :first) :status))))
(local mine (c.station))
(assert (and (= :host mine.source) (= :user mine.actor) mine.services.display))
(local worker (c.station :simulation))
(assert (and (= :guest worker.source) (= :simulation worker.actor)
             (= "Downward acceleration per step" worker.services.gravity)
             (not worker.services.seconds) (not worker.accounts) (not worker.actors)))
(assert (= "frame seconds" (table.concat (c.services :clock) " ")))
(assert (= "frame gravity" (table.concat (c.services :simulation) " ")))
(assert (= 0 (c.ask :clock :frame) (c.ask :simulation :frame)))
(local time (c.ask :clock :seconds))
(assert (and (>= time 0) (< time 86400)))
(assert (= 1 (c.ask :simulation :gravity)))
(local g (. (c.describe :gravity :simulation) 1))
(assert (and (= :guest g.source) (= :read g.access) (= "px/tick2" g.unit)))
(each [_ pair (ipairs [[:clock :gravity] [:simulation :seconds]])]
  (local [actor hidden] pair)
  (each [_ key (ipairs [hidden :nothing :gravity-long])]
    (assert (= nil (c.ask actor key) (c.describe key actor)))))
;; Even a saved namespace with the same name cannot address the live client.
(local ask c.ask)
(c.bind :clock :work :main)
(c.run :clock :work (fn [_]
  (assert (not (pcall ask :clock :seconds)))
  (assert (not (pcall c.services :simulation)))
  (assert (not (pcall c.station :simulation)))
  (assert (= :host (. (c.station :clock) :source)))
  (assert (= nil (c.describe :seconds :clock)))
  (assert (= "spaces" (table.concat (c.services :clock) " ")))))
(assert (= :command (. (c.describe :refuel) 1 :kind)))
(print "PASS Fennel guest views, zero vs missing, hidden guesses and caller checks")
