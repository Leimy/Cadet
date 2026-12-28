;; Feed --scene in linda/image.fnl, then compare with ray-trial.fnl.
;; At (160,155) sample zero points straight down +Z from (0,11000,-8Q).
;; It grazes sphere one in the left panel and cuts one tick inside on
;; the right. Coincident surfaces keep the first material in slot order.
(local geometry (dofile "mac/geometry.lua"))
(fn sphere [x y z radius material] {:kind :sphere : x : y : z : radius : material})
(fn panel [x n]
  (local objects [(sphere x 11000 0 2048 :ice)
                  (sphere -1600 6700 0 3210 :brass)
                  (sphere -8192 0 -8192 1 :ice)
                  (sphere 8191 16383 8191 4096 :lagoon)])
  (for [i 5 (- n 1)]
    (table.insert objects (sphere (- (% (* 127 i) 16000) 8000) (+ 200 (* i 14)) 6000 60 :ice)))
  (table.insert objects (sphere -1600 6700 0 3210 :lagoon))
  {:light 6 :camera 8 : objects})
(print (geometry.encode (panel 2048 5) (panel 2047 256)))
