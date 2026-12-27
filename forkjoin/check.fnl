(local p (require :host.probe))
(local s (require :host.suite))
(local suite (require :host.steps))
(local cases {:one [1 0] :pair [2 0] :three [3 0] :zero [4 0] :first [4 1]
              :half [4 2] :third [4 3] :joined [4 4] :late [4 2] :lost [4 4]})
(local workers [:client_b :mux :worker_a :worker_b])
(local result (s.sum (fcollect [i 1 4] (lshift (+ (* 0xcade i) (s.triangle 0x10000)) (- i 1)))))
(fn run [name [hz grant spent early root done w1 w2 w3 w4 reply ticks control pc extra epoch] addr t]
  (local [width completed] (. cases name))
  (local charges [w1 w2 w3 w4])
  (local unit (// hz 40))
  (local pending (- width completed))
  (local joined (= pending 0))
  (each [i charge (ipairs charges)]
    (assert (if (<= i width) (and (> charge 0) (<= charge unit)) (= charge 0))))
  (local refunds (fcollect [i 1 width] (- unit (. charges i))))
  (assert (and (= done completed) (= epoch 2) (= grant (* width unit))
               (= spent (s.sum charges)) (= (+ spent root) grant)
               (= early (s.sum refunds (+ pending 1))) (= (- root early) (s.sum refunds 1 pending))
               (= (> extra 0) (or (= name :late) (= name :lost))) (> ticks 0)
               (if joined (and (= reply result) (= pc control 0))
                   (and (= reply 1) (s.loop-pc pc addr.busy 8)
                        (> control 0) (>= (. charges pending) (// hz 500))))) name)
  (when t
    (local path [:client_a (table.unpack workers 1 width)])
    (for [i 1 (math.min (+ done 1) width)] (table.insert path :resume_worker))
    (local callback [:callback :wrong_generation :wrong_slot])
    (when (not joined) (p.extend path callback))
    (table.insert path :received)
    (when (= name :lost) (table.insert (p.extend path callback) :cancel_return))
    (when (= name :late) (p.extend path [pc :late_refused]))
    (p.same t.irq (if joined [] [pc]))
    (p.path t path))
  (local row [ticks (/ (* ticks 1e9) hz)])
  (p.extend row (s.ms hz [spent early (- root early) root]))
  (table.insert row (/ (* (+ control ticks) 1e9) hz)) row)
(suite :forkjoin (s.config true) [:one :pair :three :zero :first :half :third :joined :late :lost]
       [:one :pair :three :zero :first :half :third] run
       (fn [name [ticks ns spent early cancel total irq]]
         (p.printf "%-7s PASS spent %.6f ms completed refund %.6f ms cancel refund %.6f ms total refund %.6f ms finish to ack %g ticks (%.1f ns)%s"
                   name spent early cancel total ticks ns
                   (if (or (= name :joined) (= name :lost)) "" (string.format " IRQ to ack %.1f ns" irq)))) :group_budget__cancel)
