;; Independent serial oracle for the integer-only guest. Walk the entire
;; raster in row order. Correct Lua's floor division for negative operands.
(local scale 67108864)
(local limit (* 4 scale scale))
(local sums [0 0 0 0 0 0])
(for [row 0 1439]
  (local cy (- (// (* row scale) 720) scale))
  (var sum 0)
  (for [col 0 1919]
    (local cx (- (// (* col scale) 720) (* 2 scale)))
    (var (x y count) (values 0 0 0))
    (while (and (< count 600) (<= (+ (* x x) (* y y)) limit))
      (local u (- (* x x) (* y y)))
      (local v (* 2 x y))
      (set x (+ cx (// (if (< u 0) (+ u 67108863) u) scale)))
      (set y (+ cy (// (if (< v 0) (+ v 67108863) v) scale)))
      (set count (+ count 1)))
    (set sum (+ sum count)))
  (local k (+ (% row 6) 1))
  (tset sums k (+ (. sums k) sum)))
(print (table.concat sums " "))
