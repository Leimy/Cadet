;; Independent serial oracle for the integer-only guest. Walk the entire
;; raster in row order. Correct Lua's floor division for negative operands.
(local scale 67108864)
(local limit (* 4 scale scale))
(local image (= (. arg 1) "--image"))
(assert (or image (not (. arg 1)) (= (. arg 1) "--farm")))
(local farm (= (. arg 1) "--farm"))
(local crop (when image
  ((dofile "mac/viewport.lua") (.. "mandelbrot_640_480_32_40_row_ocean62"
                                 (if (. arg 2) (.. "_" (. arg 2)) "")))))
(fn coordinate [i extent origin]
  (if crop (// (* scale (+ (* origin extent) (* i crop.span))) (* 1920 crop.grid))
      (// (* i scale) (// extent 2))))
;; Optional source for the visualizer. Preserve exact counts so it can
;; verify every interleaved stripe before applying a colour palette.
(local raster (and farm (= (. arg 2) "--raster")
                   (assert (io.open "build/linda/farm/escape.u16" :wb))))
(local pixels [])
(local codes (fcollect [i 0 600] (string.pack "<I2" i)))
(local height (if image 3840 farm 5760 1440))
(local bins (fcollect [x 1 640] 0))
(local alphabet "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
(local half (// height 2))
(local tiles (if farm 240 6))
(local sums (fcollect [i 1 tiles] 0))
(for [row 0 (- height 1)]
  (local cy (- (coordinate row height (and crop crop.top)) scale))
  (var sum 0)
  (for [col 0 (- (if image 5120 farm 7680 1920) 1)]
    (local cx (- (if image (coordinate col 5120 crop.left) (// (* col scale) half)) (* 2 scale)))
    (var (x y count) (values 0 0 0))
    (while (and (< count 600) (<= (+ (* x x) (* y y)) limit))
      (local u (- (* x x) (* y y)))
      (local v (* 2 x y))
      (set x (+ cx (// (if (< u 0) (+ u 67108863) u) scale)))
      (set y (+ cy (// (if (< v 0) (+ v 67108863) v) scale)))
      (set count (+ count 1)))
    (when image
      (local x-bin (+ 1 (// col 8)))
      (tset bins x-bin (+ (. bins x-bin) count)))
    (when raster (tset pixels (+ col 1) (. codes (+ 1 count))))
    (set sum (+ sum count)))
  (when (and image (= 7 (% row 8)))
    (for [i 1 640]
      (local mean (// (. bins i) 64))
      (local v (if (= mean 600) 0 (<= mean 40) mean (+ 41 (// (- mean 41) 27))))
      (tset pixels i (alphabet:sub (+ v 1) (+ v 1)))
      (tset bins i 0))
    (io.write (table.concat pixels)))
  (when raster (assert (raster:write (table.concat pixels))))
  (local k (+ (% row tiles) 1))
  (tset sums k (+ (. sums k) sum)))
(when raster (assert (raster:close)))
(when (not image) (print (table.concat sums " ")))
