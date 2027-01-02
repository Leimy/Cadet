;; Extend the current desktop board with a single cold recovery bank.
;; Only the two SQLite actors need templates for large private mappings.
(local p (require :host.probe))
(local dir "build/vz/live-kernel/")
(local cold (p.read (.. dir "1/kernel.img")))
(local blank (string.rep "\0" 65536))
(with-open [out (assert (io.open (.. dir "desktop.img") :wb))]
  (fn put [pos data]
    (assert (out:seek :set pos))
    (assert (out:write data)))
  (local desktop (p.read "build/vz/desktop.img"))
  (assert (= (desktop:sub 0x480001 0x4a0000) (.. blank blank)))
  ;; The warm lab boots the original two-window desktop.
  (put 0 (desktop:sub 1 0x1180000))
  (put 0 blank)
  (put 0 cold)
  (put 16 (string.pack "<I8" 0x1200000))
  (put 0x480000 cold)
  (each [i role (ipairs [:desktop :collection])]
    (local entry (p.read (.. dir role "-entry.elf")))
    (assert (<= (length entry) 10240))
    (put (+ 0x83000 (* (- i 1) 10240)) (.. entry (blank:sub (+ 1 (length entry)) 10240)))
    (local base (+ 0x980000 (* (- i 1) 0x400000)))
    (local elf (p.read (.. "build/vz/sql/" (if (= i 1) :desktop-book :collection) ".elf")))
    (assert (<= (string.unpack "<I8" elf 97) 0x1fc000))
    (assert (<= (string.unpack "<I8" elf 153) 0x4000))
    (put (+ base 0x1fc000) (desktop:sub (+ base 0x200001) (+ base 0x204000)))))
