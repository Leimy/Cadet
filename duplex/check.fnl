(local p (require :host.probe))
(local s (require :host.suite))
(local opts (s.config))
(fn run [name]
  (local n (if (= name :trace) 8 4096))
  (local (w t a) (s.guest opts.engine (.. "build/duplex/" name) {:cpus 2 :timeout 10 :quiet (= name :stress)}))
  (local [hz initial calls spent available wakes grant forced-c forced-r cancel reply duplicate stale retries wins command] w)
  (assert (and (= initial (* 10 hz) (+ spent available)) (= grant (// hz 20))
               (> spent 0) (<= spent (* n grant)) (= forced-c forced-r (// n 4))
               (= (+ cancel reply) (// n 2)) (= command 0)
               (= n calls wins wakes duplicate stale)) name)
  (when t
    (assert (= (length t.pcs) (+ 4 (* n 3))))
    (p.same [(table.unpack t.pcs 1 4)] [a.client_a a.bad_slot a.activated a.duplicate_denied])
    (assert (and (= n (p.count t.log "[SVC] on CPU 1")) (= (+ 4 (* 2 n)) (p.count t.log "[SVC] on CPU 0"))
                 (= 2 (p.count t.log "handled as PSCI call")) (= 0 (p.count t.log "[IRQ]"))))
    (for [i 0 (- n 1)]
      (local (x y wake) (table.unpack t.pcs (+ 5 (* i 3)) (+ 7 (* i 3))))
      (local first (if (= i 0) a.callback a.cancel_again))
      (local second (if (= i 0) a.service a.receive_next))
      (assert (and (= wake a.received)
                   (or (and (= x first) (= y second)) (and (= y first) (= x second)))) i)))
  [cancel reply retries])
(run :trace)
(local totals [0 0 0])
(for [i 1 opts.runs]
  (each [j value (ipairs (run :stress))] (tset totals j (+ value (. totals j)))))
(p.printf "%s PASS %d calls, one winner and wake per call, unforced cancel %d reply %d exclusive retries %d"
          opts.engine (* 4096 opts.runs) (table.unpack totals))
