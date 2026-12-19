(local {: actor : supervise} (require :sextant))

(print (supervise (actor :scheduler 5)
                  (actor :successor 3)))
