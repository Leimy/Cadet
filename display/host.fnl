(local painter (require :display.painter))
(local [name theme] arg)
(assert (and (= (length arg) 2) ((. (require :display.volume) :valid) name)) "invalid surface name")
(painter.show name theme (painter.run (assert (io.read 65537)) theme))
