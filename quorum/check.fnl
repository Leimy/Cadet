(local p (require :host.probe))
(local s (require :host.suite))
(local suite (require :host.steps))
(local names [:first :pair :three :four :dissent :split :smp])
(local counts {:first 1 :pair 2 :three 3 :four 4 :dissent 4 :split 4 :smp 3})
(s.same-images "build/quorum" names)
(fn run [name [hz spent early closed w1 w2 w3 w4 mask decision ticks stop held epoch final settled] addr t]
  (local remote (= name :smp))
  (local n (. counts name))
  (local unit (// hz 20))
  (local charged [w1 w2 w3 w4])
  (each [i x (ipairs charged)]
    (assert (if (or (<= i n) (= i 4)) (and (> x 0) (<= x unit)) (= x 0))))
  (assert (and (= mask (- (lshift 1 n) 1)) (= decision (if (= name :split) 0 37)) (= epoch 2)
               (= spent (s.sum charged)) (= early (- (* n unit) (s.sum charged 1 n))) (> ticks 0)
               (= held (if remote unit 0))
               (= closed (- (* 4 unit) spent (if remote (- held w4) 0)))
               (= (+ final spent) (* 4 unit))
               (if remote (and (< 0 stop w4) (<= (math.max stop ticks) settled))
                   (and (= settled 0) (s.loop-pc stop addr.busy 8)))) name)
  (when t
    (local path (if remote [:client_a :remote_run :remote_loop :started] [:client_a :worker_b :started]))
    (each [i worker (ipairs [:client_b :mux :worker_a])]
      (when (<= i n) (p.extend path [worker :vote])))
    (when (= n 4) (p.extend path [stop :vote]))
    (p.extend path [:duplicate_refused :slot_refused :epoch_refused :closed])
    (when remote
      ;; CPU 1 may signal readiness before TCG prints the second ERET.
      (when (= (. t.pcs 3) addr.started) (tset path 3 :started) (tset path 4 :remote_loop))
      (assert (and (string.find t.log "[SVC] on CPU 1" 1 true)
                   (>= (string.find t.log "[IRQ]" 1 true)
                       (string.find t.log (string.format "ELR %#x" addr.closed) 1 true)))))
    (p.same (icollect [cpu (string.gmatch t.log "%[IRQ%] on CPU (%d+)")] cpu) [(if remote "1" "0")])
    (p.path t path))
  (local row [(/ (* ticks 1e9) hz)])
  (p.extend row (s.ms hz [early (- closed early) (- final closed) final]))
  (p.extend row [(if remote (/ (* stop 1e6) hz) 0) (/ (* settled 1e6) hz)]))
(suite :quorum (s.config true) names [:first :pair :three] run
       (fn [name [ns early immediate deferred refund stop settled]]
         (p.printf "%-8s PASS decision %d revoke to controller %.1f ns refunds in ms early %.6f local %.6f remote %.6f total %.6f%s"
                   name (if (= name :split) 0 37) ns early immediate deferred refund
                   (if (= name :smp) (string.format " remote IRQ %.3f us settled %.3f us" stop settled) ""))))
