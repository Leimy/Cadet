;; Both QEMU desktops start with the same kernel and initial actor.
(local p (require :host.probe))
(local prefix (if (= (. arg 1) "--warehouse") "build/warehouse/" ""))
(local kernel (p.read "build/native/initial/kernel.img"))
(local program (p.read "build/display/initial/desktop.bin"))
(fn pad [body size]
  (assert (<= (length body) size) "boot window changed")
  (.. body (string.rep "\0" (- size (length body)))))
(fn save [name data]
  (local file (.. prefix "build/display/" name))
  (p.write (.. file ".tmp") data)
  (assert (os.rename (.. file ".tmp") (.. file ".img"))))
(assert (< 0x5f000 (length program) 0x67001) "boot windows changed")
;; Rights, spare contexts, allowance (ms), extra ELFs, board grant, period (ms).
(local image (.. (pad kernel 0x20000) (pad (string.pack "<I8I8I8I8I8I8" 3 47 4 0 3 16) 4096) program))
(local base 0x40080000)
(local link (p.read "build/display/initial/desktop.map"))
(var end-data 0)
(each [section addr size (string.gmatch (.. "\n" link) "\n%.(%w+)%s+(0x%x+)%s+(0x%x+)")]
  (when (or (= section :data) (= section :bss))
    (set end-data (math.max end-data (+ (tonumber addr) (tonumber size))))))
(assert (and (< 0 end-data 0x40103001) (<= (+ base (length image)) 0x40103000))
        "bootstrap storage overlaps user data")
(local pieces [image])
(var cursor (+ base (length image)))
(fn put [address data]
  (table.insert pieces (pad "" (- address cursor)))
  (table.insert pieces data)
  (set cursor (+ address (length data))))
(fn extension [name] (p.read (.. prefix "build/net/initial/" name ".elf")))
(each [i name (ipairs [:desktop-entry :collection-entry])]
  (put (+ 0x40103000 (* 10240 (- i 1))) (pad (extension name) 10240)))
(each [i name (ipairs [:desktop-book :collection])]
  (local elf (extension name))
  (local root (+ 0x40a00000 (* 0x400000 (- i 1))))
  (local (stride count) (string.unpack "<I2I2" elf 55))
  (assert (and (= (string.unpack "<I8" elf 25) root) (= stride 56) (= count 2)) "unexpected SQLite extension")
  (for [j 0 1]
    (local (kind flags pos va pa size mem) (string.unpack "<I4I4I8I8I8I8I8I8" elf (+ 65 (* 56 j))))
    (assert (and (= kind 1) (= flags (+ 5 j)) (= va pa (+ root (* j 0x200000)))
                 (> size 0) (<= size mem 0x200000) (<= 0 pos (- (length elf) size)))
            "unexpected extension segment")
    (put pa (string.sub elf (+ pos 1) (+ pos size)))))
(put 0x41200000 "")
(save :live image)
(save :desktop (table.concat pieces))
(print "Packed one initial EL0 program and two storage services, no desktop client images")
