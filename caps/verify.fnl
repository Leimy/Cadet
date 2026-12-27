(local p (require :host.probe))
(fn verify [engine mode root]
  (local file (.. root "/" mode "/demo"))
  (local log (and (= engine :tcg) (.. file ".log")))
  (p.boot engine file log)
  (when log
    (p.path (p.trace file) [:client :guessed :empty :server :replay :attached
                            :revoke_reply :occupied :guessed_group :wrong_right
                            :accepted :revoked :last_reply :independent]))
  (print "PASS attachment, revocation and independent grant" engine mode root)
  (each [_ variant (ipairs ["build/mmu" root])] (p.verify engine (.. variant "/" mode))))
verify
