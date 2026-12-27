;; One immutable painter slot and one opaque libdraw frame over vsock.
(local h (require :host))
(local p (require :host.probe))
(local temp (require :host.temporary))
(local width 384)
(local height 240)
(local themes {:dusk 0 :night 1 :dawn 2})
(fn install [image elf theme]
  (assert (and (<= 120 (length elf) 65536) (= (elf:sub 1 7) (string.char 127 69 76 70 2 1 1))))
  (assert (and (= (elf:sub 17 40) (string.pack "<I2I2I4I8I8" 2 183 1 0 64))
               (= (elf:sub 53 58) (string.pack "<I2I2I2" 64 56 1))) "expected AArch64 painter at zero")
  (local (kind flags offset va pa n mem align) (string.unpack "<I4I4I8I8I8I8I8I8" elf 65))
  (assert (and (= kind 1) (= flags 5) (= offset align 4096) (= va pa 0) (= n mem)
               (<= 4 n 32764) (<= (+ n offset) (length elf))) "invalid painter segment")
  (assert (and (> (length image) 98304) (= (image:sub 65537 98304) (string.rep "\0" 32768))) "bad template")
  (.. (image:sub 1 65536) (string.pack "<c32764I4" (elf:sub (+ 1 offset) (+ offset n)) (assert (. themes theme)))
      (image:sub 98305)))
(fn receive [read]
  (local rows [])
  (for [y 0 (- height 1)]
    (assert (= (read 21) (.. "y" (string.pack "<I4i4i4i4i4" 0 0 y width (+ y 1)))) "invalid surface rectangle")
    (local row (read (* width 4)))
    (assert (= (length row) (* width 4)) "short row")
    (for [i 4 (length row) 4] (assert (= (row:byte i) 255) "non-opaque row"))
    (table.insert rows row))
  (assert (= (read 1) "v") "missing draw flush")
  (table.concat rows))
(fn drawterm []
  (local local-bin "build/drawterm-cadet/drawterm")
  (or (os.getenv :CADET_DRAWTERM) (and (h.info local-bin) local-bin) (.. (os.getenv :HOME) "/srcs/drawterm/drawterm")))
(fn run [elf theme]
  (local launcher (or (os.getenv :NINE_VZ) (.. (os.getenv :HOME) "/srcs/9vz/9vz")))
  (local here (string.match (p.run ["pwd"]) "^(.+)\n$"))
  (var pixels nil)
  (temp (fn [dir]
    (local boot (.. dir "/keel.img"))
    (local file (.. dir "/frame"))
    (p.write boot (install (p.read "build/display/vz.img") elf theme))
    (local (_ _ log) (p.run ["sh" "-c" "exec \"$@\" </dev/null >/dev/null" "painter"
                             "env" (.. "CADET_FRAME=" file) launcher "-nonet" "-cpus" "1" "-mem" "1" "-kernel" boot
                             "-console" "-drawterm" (.. here "/display/receive") "-consolelog" ""] 8))
    (assert (and (log:find "state: stopped" 1 true) (h.info file)) log)
    (set pixels (p.read file))
    (assert (= (length pixels) (* width height 4)))))
  pixels)
(fn show [name theme pixels]
  (local endpoint (os.getenv :CADET_DISPLAY))
  (if endpoint
      (with-open [conn (h.socket endpoint)]
        (conn:send (.. name " " theme "\n" pixels))
        (assert (= "\6" (conn:read 1)) "surface rejected"))
      ((. (require :net.screen) :window) (drawterm) (fn [desk]
        (assert (and (>= desk.w width) (>= desk.h height)))
        (local row (* 4 width))
        (local bg "\x26\x20\x12\xff")
        (local x (// (- desk.w width) 2)) (local y (// (- desk.h height) 2))
        (local parts [(string.rep bg (+ (* y desk.w) x))])
        (for [i 1 height]
          (table.insert parts (pixels:sub (+ 1 (* row (- i 1))) (* row i)))
          (when (< i height) (table.insert parts (string.rep bg (- desk.w width)))))
        (table.insert parts (string.rep bg (+ (* (- desk.h height y) desk.w) (- desk.w width x))))
        (desk.present (table.concat parts))
        (desk.verify)
        (h.poll [] 3000)))))
{: install : receive : themes : drawterm : run : show}
