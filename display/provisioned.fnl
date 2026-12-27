;; Dependency hint only. Validate the actual disk again under lock at mount.
(local h (require :host))
(local v (require :display.volume))
(var root ".cadet-live")
(each [i option (ipairs arg)]
  (local name (if (= option "--desk") (or (. arg (+ i 1)) "") (option:match "^%-%-desk=(.*)$")))
  (when name
    (when (not (v.valid name)) (os.exit 1))
    (set root (.. ".cadet-desktops/" name))))
(local path (.. root "/spaces.raw"))
(when (not= :file (h.info path)) (os.exit 1))
(with-open [file (assert (io.open path :rb))]
  (file:seek :set 572)
  (when (not= (file:read 4) (string.pack ">I4" 1)) (os.exit 1)))
