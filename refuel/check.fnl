(local p (require :host.probe))
(local s (require :host.suite))
(fn run [engine name]
  (local (words t addr) (s.guest engine (.. "build/refuel/" name)))
  (local [hz grant-a a balance-a refund-a grant-b b balance-b refund-b
          pc resumed first last sp done refused] words)
  (local unit (// hz 200))
  (local exhausted (= name :exhaust))
  (assert (and (= pc resumed) (s.loop-pc pc addr.work 12)
               (= sp (- (+ addr._start (* 14 4096)) 16)) (< 0 first last)
               (= done (if (= name :finish) 1 0)) (= refused (+ 11 done))
               (= grant-a grant-b (if exhausted unit (* 8 unit)))
               (>= a unit) (> unit 0) (> b 0)
               (= (+ a refund-a) grant-a) (= (+ b refund-b) grant-b)
               (= (+ balance-a a) (* 3 (// hz 50))) (= (+ balance-b b) (* 4 (// hz 50)))
               (if exhausted (= refund-a refund-b 0) (and (> refund-a 0) (> refund-b 0)))) name)
  (when t
    (local targets [addr.child addr.outsider addr.patron addr.rival addr.parent_replay addr.patron_run addr.replay])
    (assert (= (length t.irq) (if (= name :finish) 1 2)))
    (assert (= (. t.irq 1) pc))
    (each [_ ip (ipairs t.irq)] (assert (s.loop-pc ip addr.work 12)))
    (p.same (icollect [_ ip (ipairs t.pcs) ] (when (s.at targets ip) ip)) targets)
    (p.same (icollect [_ ip (ipairs t.pcs) ] (when (>= ip addr.child) ip)) [addr.child pc])
    (fn next-pc [ip] (. t.pcs (+ 1 (s.at t.pcs ip))))
    (assert (= (next-pc addr.child) (- addr.first_stop 4)))
    (assert (= (next-pc addr.patron_run) pc))
    (assert (= (next-pc pc) (- addr.second_stop 4))))
  (p.extend (s.ms hz [a refund-a b refund-b]) [pc first last]))
(s.samples (s.config) [:finish :spin :exhaust] run
  (fn [name [a ra b rb] [_ _ _ _ pc first last]]
    (p.printf "%-7s PASS PC %#x X24 %d -> %d ms A spent %.6f refund %.6f B spent %.6f refund %.6f"
              name pc first last a ra b rb)) true)
