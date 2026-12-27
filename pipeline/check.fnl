(local p (require :host.probe))
(local s (require :host.suite))
(local suite (require :host.steps))
(local stages [:mux :client_b :worker_a :worker_b])
(local depths [:mux :compiler :optimizer :generator])
(local result (+ 0xcade 15 (s.triangle 0x2000000)))
(fn run [name [hz grant root spent epoch depth mux compiler opt gen pc data reply ticks control extra] addr t]
  (local charges [mux compiler opt gen])
  (local success (= name :reply))
  (assert (and (= depth (or (s.at depths name) 4))
               (= grant (// hz (if (= name :empty) 500 4)))
               (= epoch 2) (= (+ root spent) (// hz 4))
               (= spent (s.sum charges)) (> spent 0) (<= spent grant)
               (= (= spent grant) (= name :empty)) (= (> extra 0) (= name :late)) (> ticks 0)
               (if success (and (= reply result) (= pc data control 0))
                   (and (= reply 1) (s.loop-pc pc addr.busy 8)
                        (= data (- (+ 0xcade (lshift 1 depth)) 1))
                        (> control 0) (>= spent (// hz 500))))) name)
  (each [i n (ipairs charges)] (assert (= (> n 0) (<= i depth))))
  (when t
    (local path [:client_a (table.unpack stages 1 depth)])
    (when (not success) (p.extend path [:callback :wrong_generation :wrong_slot]))
    (table.insert path :received)
    (when (= name :late) (p.extend path [pc :late_refused]))
    (p.same t.irq (if success [] [pc]))
    (p.path t path))
  [ticks (/ (* ticks 1e9) hz) (/ (* spent 1000) hz) (/ (* (- grant spent) 1000) hz) (/ (* (+ control ticks) 1e9) hz)])
(suite :pipeline (s.config true) [:mux :compiler :optimizer :generator :reply :late :empty]
       [:mux :compiler :optimizer :generator :empty] run
       (fn [name [ticks ns spent refund total]]
         (p.printf "%-10s PASS finish to ack %g ticks (%.1f ns) spent %.6f ms refund %.6f ms%s" name ticks ns spent refund
                   (if (= name :reply) "" (string.format " IRQ to ack %.1f ns" total)))) :donation__close)
