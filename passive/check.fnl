(local p (require :host.probe))
(local s (require :host.suite))
(local opts (s.config))
(local rounds {:trace 8 :stress 2048 :swapped 2048 :exhaust 1 :overrun 1})
(local expiry {:exhaust 0 :overrun 1})
(s.same-images "build/passive" [:trace :stress :swapped :exhaust :overrun])
(fn run [engine name]
  (local n (. rounds name))
  (local (w t a) (s.guest engine (.. "build/passive/" name) {:cpus 2 :timeout 10 :quiet (= n 2048)}))
  (assert (and (= (. w 1) (. w 9)) (= n (+ (. w 6) (. w 14)))) name)
  (local row [])
  (for [cpu 0 1]
    (local [hz grant spent available wakes wins waited held] [(table.unpack w (+ 1 (* cpu 8)))])
    (assert (and (> hz 0) (= grant (// hz (if (= cpu 0) 50 25))) (= n wakes) (= held 0)
                 (= (+ spent available) (* 10 hz)) (> waited 0)) name)
    (assert (if (= name :exhaust) (and (= wins (- 1 cpu)) (= spent (if (= cpu 0) grant 0)))
                (= name :overrun) (and (= wins (- 1 cpu)) (if (= cpu 0) (< 0 spent grant) (= spent grant)))
                (and (<= (// n 4) wins (// (* 3 n) 4)) (< 0 spent (* n grant)))) name)
    (p.extend row [(- wins (// n 4)) (/ (* spent 1e6) (* n hz)) (/ (* waited 1e6) (* n hz))])
    (when t
      (local replies (if (or (= name :trace) (and (= name :overrun) (= cpu 0))) n 0))
      (assert (= (p.count t.log (.. "[SVC] on CPU " cpu)) (+ 2 n replies)))))
  (when t
    (local expected {a.client_a 1 a.client_b 1 a.bad_funding 2 a.received (* 2 n) a.mux 1})
    (when (not= name :exhaust) (tset expected a.receive_next (- (* 2 n) 1)))
    (each [_ pc (ipairs t.pcs)] (tset expected pc (- (assert (. expected pc)) 1)))
    (each [_ left (pairs expected)] (assert (= left 0)))
    (assert (= 2 (p.count t.log "handled as PSCI call")))
    (p.same (icollect [cpu (string.gmatch t.log "%[IRQ%] on CPU (%d+)")] (tonumber cpu)) [(. expiry name)]))
  row)
(each [_ name (ipairs [:trace :exhaust :overrun])]
  (local [_ ac _ _ bc bw] (run opts.engine name))
  (p.printf "%s PASS A spent %.2f us B spent %.2f us waited %.2f us" name ac bc bw))
(local totals {:stress [0 0] :swapped [0 0]})
(s.samples opts [:stress :swapped]
  (fn [engine name]
    (local row (run engine name))
    (each [i col (ipairs [1 4])] (tset totals name i (+ (. totals name i) (. row col)))) row)
  (fn [name [_ ac aw _ bc bw]]
    (p.printf "%s PASS %d pairs, unforced first A/B %d/%d service us %.3f/%.3f wait us %.3f/%.3f"
              name (* 2048 opts.runs) (. totals name 1) (. totals name 2) ac bc aw bw)))
