;; The viewer and exports share the palette. No fractal calculation here.
(local alphabet "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
(local stops [[0 4 10 24] [1 11 24 57] [3 16 47 100] [6 24 109 162]
              [10 56 195 205] [16 221 244 194] [23 255 182 100]
              [32 237 100 79] [40 173 61 101] [42 67 50 115] [45 32 126 166]
              [49 95 224 209] [53 255 216 130] [57 219 93 87] [61 47 41 98]
              [62 22 38 54] [63 24 41 59]])
(local orbit [[0 3 6 17] [3 16 26 48] [7 45 68 101] [12 99 137 174] [17 179 214 232] [21 249 254 255]
              [22 23 7 17] [26 98 30 23] [31 208 75 29] [36 255 162 57] [39 255 224 156] [41 255 254 243]
              [42 2 13 30] [46 1 53 87] [51 4 133 162] [56 46 214 206] [59 165 251 238] [61 247 255 255]
              [62 22 38 54] [63 24 41 59]])
(fn color [stops v]
  (var j 2)
  (while (> v (. stops j 1)) (set j (+ 1 j)))
  (local a (. stops (- j 1)))
  (local b (. stops j))
  (local t (/ (- v (. a 1)) (- (. b 1) (. a 1))))
  (fcollect [i 2 4] (math.floor (+ 0.5 (* (- 1 t) (. a i)) (* t (. b i))))))
(local colors (fcollect [i 0 63] (color stops i)))
(local studio (fcollect [i 0 63] (color orbit i)))
(when (and arg (= (. arg 1) "--palette"))
  (each [_ rgb (ipairs (if (= (. arg 2) :orbit) studio colors))] (io.write (string.char (table.unpack rgb)))))
(local indices (fcollect [i 1 62] (alphabet:sub i i)))
(local lookup (collect [i char (ipairs indices)] char (- i 1)))
(fn position [i] (values (* 32 (% i 20)) (* 40 (// i 20))))
(fn raster [tiles]
  (assert (= 240 (length tiles)))
  (local bands [])
  (var last 0)
  (each [_ [i rev worker bytes] (ipairs tiles)]
    (assert (and (<= 0 i 239) (> rev last) (= 1280 (length bytes))
                 (bytes:match "^%w+$") (worker:match "^%a+%d+$")))
    (set last rev)
    (local (x y) (position i))
    (for [j 0 39]
      (local k (+ 1 (// x 32) (* 20 (+ y j))))
      (assert (not (. bands k)))
      (tset bands k (bytes:sub (+ 1 (* j 32)) (* 32 (+ j 1))))))
  (table.concat bands))
;; A GIF frame is one published rectangle. Reset the LZW dictionary
;; every 56 literals, keeping every code seven bits wide.
(fn animation [tiles ?palette]
  (local pieces [])
  (fn push [data] (table.insert pieces data))
  (push "GIF89a")
  (push (string.pack "<I2I2BBB" 640 480 245 62 0))
  (each [_ rgb (ipairs (or ?palette colors))] (push (string.char (table.unpack rgb))))
  (push "!\255\11NETSCAPE2.0\3\1\0\0\0")
  (fn frame [x y w h delay data]
    (push (string.pack "<BBBBI2BBBI2I2I2I2BB" 33 249 4 4 delay 0 0 44 x y w h 0 6))
    (var (bits n) (values 0 0))
    (local block [])
    (fn flush [] (push (.. (string.char (length block)) (table.concat block))))
    (fn emit [v]
      (set bits (bor bits (lshift v n)))
      (set n (+ n 7))
      (when (>= n 8)
        (table.insert block (string.char (band bits 255)))
        (set bits (rshift bits 8))
        (set n (- n 8))
        (when (= 255 (length block))
          (flush)
          (for [k 255 1 -1] (tset block k nil)))))
    (for [i 1 (* w h)]
      (when (= 1 (% i 56)) (emit 64))
      (emit (if data (. lookup (data:sub i i)) 62)))
    (emit 65)
    (when (> n 0) (table.insert block (string.char bits)))
    (when (> (length block) 0) (flush))
    (push "\0"))
  (frame 0 0 640 480 20 nil)
  (each [i [k] (ipairs tiles)]
    (local (x y) (position k))
    (frame x y 32 40 (if (= i 240) 260 5) (. tiles i 4)))
  (push ";")
  (table.concat pieces))
(fn bitmap [text ?palette]
  (local bgr (collect [char i (pairs lookup)]
               char (string.reverse (string.char (table.unpack (. (or ?palette colors) (+ i 1)))))))
  (.. "BM" (string.pack "<I4I4I4I4i4i4I2I2" (+ 54 (* 640 480 3))
                       0 54 40 640 -480 1 24) (string.rep "\0" 24)
      (string.gsub text "." bgr)))
{: colors : studio : alphabet : raster : animation : bitmap}
