;; Local Drawterm 9P. Only the host supplies device names and messages.
(local h (require :host))
(local p (require :host.probe))
(local s (require :host.stream))
(local temporary (require :host.temporary))
(local pack string.pack)
(local unpack string.unpack)
(fn screen [link]
  (local d {: link :limit 65536})
  (fn d.send [kind bytes tag] (link:send (.. (pack "<I4BI2" (+ 7 (length bytes)) kind tag) bytes)))
  (fn d.reply []
    (local (n kind tag) (unpack "<I4BI2" (link:read 7)))
    (assert (<= 7 n d.limit) "invalid 9P header")
    (local data (if (= n 7) "" (link:read (- n 7))))
    (assert (not= kind 107) (data:sub 3))
    (values tag kind data))
  (fn d.rpc [type-id bytes ?tag]
    (local tag (or ?tag 1))
    (d.send type-id bytes tag)
    (local (got kind data) (d.reply))
    (assert (and (= tag got) (= kind (+ 1 type-id))) "unexpected 9P reply")
    data)
  (fn d.open [id path ?mode]
    (local parts (icollect [name (path:gmatch "[^/]+")] (pack "<s2" name)))
    (local walked (d.rpc 110 (.. (pack "<I4I4I2" 1 id (length parts)) (table.concat parts))))
    (assert (= (unpack "<I2" walked) (length parts)) "incomplete 9P walk")
    (d.rpc 112 (pack "<I4B" id (or ?mode 2))))
  (fn d.read [id n]
    (local value (d.rpc 116 (pack "<I4I8I4" id 0 n)))
    (assert (and (= (length value) (+ n 4)) (= n (unpack "<I4" value))) "short draw read")
    (value:sub 5))
  (fn d.write [data]
    (assert (= (d.rpc 118 (pack "<I4I8s4" 3 0 data)) (pack "<I4" (length data))) "short draw write"))
  (fn d.attach []
    (d.open 2 "dev/draw/new")
    (local f (s.words (d.read 2 144)))
    (assert (and (= 12 (length f)) (= (. f 3) :a8r8g8b8)) "unexpected draw control record")
    (d.open 3 (.. "dev/draw/" (math.tointeger (. f 1)) "/data"))
    (set d.x (math.tointeger (. f 5))) (set d.y (math.tointeger (. f 6)))
    (set d.w (- (math.tointeger (. f 7)) d.x)) (set d.h (- (math.tointeger (. f 8)) d.y))
    (set d.rows (// (- d.limit 44) (math.max 1 (* 4 d.w))))
    (assert (and (<= 1 d.w 4096) (<= 1 d.h 4096) (> d.rows 0)) "unsupported display")
    (set d.last nil))
  (fn strips [pixels visit]
    (assert (= (length pixels) (* 4 d.w d.h)) "incomplete frame")
    (for [y 0 (- d.h 1) d.rows]
      (local last (math.min d.h (+ y d.rows)))
      (local rect (pack "<I4i4i4i4i4" 0 d.x (+ d.y y) (+ d.x d.w) (+ d.y last)))
      (local i (+ 1 (* 4 d.w y))) (local j (* 4 d.w last))
      (visit rect (pixels:sub i j) i j)))
  (fn d.present [pixels]
    (strips pixels (fn [rect data i j]
                     (when (or (not d.last) (not= data (d.last:sub i j))) (d.write (.. "y" rect data)))))
    (d.write "v") (set d.last pixels))
  (fn d.verify []
    (strips d.last (fn [rect data]
                     (d.write (.. "r" rect))
                     (assert (= data (d.read 3 (length data))) "Drawterm readback differs")))
    (p.printf "PASS Drawterm readback %dx%d via /dev/draw" d.w d.h))
  (d.send 100 (pack "<I4s2" d.limit "9P2000") 65535)
  (local expected (pack "<I4BI2" 19 101 65535))
  (var header (link:read 7))
  (for [i 1 32 &until (= header expected)] (set header (.. (header:sub 2) (link:read 1))))
  (assert (= header expected) "missing Drawterm Rversion")
  (local version (link:read 12))
  (set d.limit (math.min d.limit (unpack "<I4" version 1) 65536))
  (assert (= (version:sub 5) (pack "<s2" "9P2000")))
  (d.rpc 104 (pack "<I4I4s2s2" 1 0xffffffff :cadet ""))
  (d.attach)
  d)
(fn window [binary use]
  (temporary (fn [root]
    (with-open [link (h.spawn [binary "-D" "-r" root])] (use (screen link) root)))))
(fn monitor [binary use]
  ;; Queue snapshots to a separate process so painting never stalls a guest.
  (with-open [job (h.spawn ["build/policy/host-fnl" "net/monitor.fnl" binary])]
    (assert (= (s.line job) :ready))
    (use (fn [side fields] (s.send job [side fields])))
    (job:finish)
    (print (s.line job))
    (assert (= 0 (job:wait 10)))))
{: screen : window : monitor}
