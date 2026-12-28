;; An editable starter. Coordinates are integers in the same units as c.sphere.
;; Only the desktop runs this function, once when making the example.
(fn []
  (local objects [{:kind :sphere :x 0 :y 7360 :z 0 :radius 3030 :material :brass}])
  (each [ring material (ipairs [:ice :lagoon :brass])]
    (local roll (* (- ring 2) (/ math.pi 3)))
    (local r (+ 5250 (* ring 730)))
    (for [k 0 71]
      (local a (* (+ k (* 3 ring)) (/ math.pi 36)))
      (local u (* r (math.cos a)))
      (local v (* r 0.36 (math.sin a)))
      (local z (* r 0.933 (math.sin a)))
      (table.insert objects
        {:kind :sphere : material
         :x (math.floor (- (* u (math.cos roll)) (* v (math.sin roll))))
         :y (math.floor (+ 7360 (* 0.16 z) (* u (math.sin roll)) (* v (math.cos roll))))
         :z (math.floor z)
         :radius (if (= 0 (% k 18)) 473 208)})))
  objects)
