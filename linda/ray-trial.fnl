;; Benchmark only. One fresh Keel VM per Mac, no production Station changes.
;; Reuse the actual frozen panel data from the image under test.
(local h (require :host))
(local p (require :host.probe))
(fn word [v] (string.pack "<I8" v))
(fn read [proc n]
  (assert (proc:ready 45000) "trial stalled")
  (proc:read n))
(fn number [proc] (string.unpack "<I8" (read proc 8)))
(fn node [width]
  (local (wire fd) (h.pair))
  (with-open [link wire pass fd
              guest (h.spawn ["build/vz/machine" (tostring (+ 2 width)) "build/vz/trial.img" "-" "-" (tostring (fd:fd))] fd)]
    (pass:close)
    (local hz (number guest))
    (io.write (word hz))
    (io.flush)
    (guest:send (assert (io.read (* 518 8))))
    (assert (= width (number guest)))
    (io.write (word width))
    (io.flush)
    (for [i 0 11]
      (guest:send (assert (io.read 1)))
      (io.write (read guest 8))
      (for [lane 1 width] (io.write (read guest 1024)))
      (io.flush))
    (guest:finish)
    (assert (= 0 (guest:wait 10)))))
(when (= (. arg 1) :node) (node (assert (tonumber (. arg 2)))) (os.exit 0))

(local bundle (require :net.bundle))
(local geometry (dofile "mac/geometry.lua"))
(local image (h.json (p.read (.. (assert (. arg 1) "supply an Orbit image directory") "/pixels.json"))))
(local view ((dofile "mac/viewport.lua") image.layout))
(local packet [])
(each [_ panel (ipairs [view.parent view.fork])]
  (table.insert packet (string.pack "<I8I8I8" panel.light panel.camera (length panel.objects)))
  (for [i 1 256]
    (local b (. panel.objects i))
    (table.insert packet (word (if b (geometry.pack b :sphere) 0)))))
(local data (table.concat packet))
(local binary "build/policy/host-fnl")
(local path "linda/ray-trial.fnl")
(local host (. arg 2))
(local bytes (and host (p.run ["env" "COPYFILE_DISABLE=1" "tar" "-czhf" "-" binary "build/policy/fennel"
                                "host/probe.fnl" path "build/vz/machine" "build/vz/trial.img"] 30)))
(local seen {})
(local alphabet (. (require :linda.pixels) :alphabet))
(fn verify [tile raw]
  (assert (not (. seen tile)))
  (local chars [])
  (for [i 1 1024 8]
    (var v (string.unpack "<I8" raw i))
    (for [j 1 10]
      (local k (+ 1 (% v 64)))
      (assert (<= k 62))
      (table.insert chars (alphabet:sub k k))
      (set v (// v 64))))
  (tset seen tile (table.concat chars)))
(fn compare [a ?b]
  (local nodes [{:proc a :width 8 :offset 0}])
  (when ?b (table.insert nodes {:proc ?b :width 32 :offset 8}))
  (each [_ n (ipairs nodes)] (tset n :hz (number n.proc)) (n.proc:send data))
  (each [_ n (ipairs nodes)] (assert (= n.width (number n.proc))) (p.printf "%d workers ready at %d Hz" n.width n.hz))
  (local elapsed [0 0])
  (for [wave 0 5]
    (for [pass 0 1]
      (local mode (if (= (% wave 2) pass) 1 2))
      (each [_ n (ipairs nodes)] (n.proc:send (string.char (+ (* 2 wave) pass))))
      (var span 0)
      (each [_ n (ipairs nodes)]
        (local seconds (/ (number n.proc) n.hz))
        (assert (> seconds 0))
        (set span (math.max span seconds))
        (local bytes (read n.proc (* n.width 1024)))
        (if (= pass 0) (tset n :first bytes)
            (do (assert (= n.first bytes) (.. "BVH disagreement in wave " wave))
                (for [lane 0 (- n.width 1)]
                  (local index (% (* 97 (+ (* 40 wave) n.offset lane)) 240))
                  (verify index (bytes:sub (+ 1 (* 1024 lane)) (* 1024 (+ lane 1))))))))
      (tset elapsed mode (+ (. elapsed mode) span))
      (p.printf "wave %d  %s  %.6f s" wave (if (= mode 1) :linear :bvh) span)))
  (each [_ n (ipairs nodes)] (assert (= 0 (n.proc:wait 10))))
  (assert (= 240 (length image.tiles)))
  (var matched 0)
  (each [_ [index _ _ pixels] (ipairs image.tiles)]
    (when (. seen index)
      (assert (= pixels (. seen index)) (.. "Station mismatch for tile " index))
      (tset seen index nil)
      (set matched (+ matched 1))))
  (assert (= matched (if ?b 240 48)))
  (p.printf "PASS %d pixels match linear, BVH and Station. Linear %.6fs, BVH %.6fs, %.2fx"
            (* matched 1280) (. elapsed 1) (. elapsed 2) (/ (. elapsed 1) (. elapsed 2))))
(with-open [a (h.spawn [binary path :node "8"])]
  (if host
      (with-open [b (h.spawn (bundle.ssh host (bundle.bootstrap (length bytes) (.. path " node 32"))))]
        (b:send bytes)
        (compare a b))
      (compare a)))
