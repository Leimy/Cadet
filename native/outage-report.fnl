(local r (require :host.report))
(local cases [])
(each [_ [name title] (ipairs [[:case9 "CPU powered off"] [:case7 "Delayed read"] [:case8 "Late reply"]
                               [:case6 "Lost first turn"] [:case10 "Budget exhausted"]])]
  (local row (assert (r.first (.. "SELECT a.id,a.hz,a.total,a.grant_ns,a.charge_ns,r.asid,f.*
    FROM attempts a JOIN native_runs r ON r.attempt=a.id JOIN native_fences f ON f.attempt=a.id
    WHERE a.space='@" name "'")) name))
  (local turns (r.query (.. "SELECT s.cpu,s.started,s.finished,c.generation FROM native_slices s
    JOIN native_claims c USING(attempt,seq) WHERE s.attempt=" row.id " ORDER BY s.seq")))
  (local cap (// (* row.grant_ns row.hz) 1000000000))
  (var left cap)
  (local spans [])
  (local zero (math.min row.started (. turns 1 :started)))
  (each [i turn (ipairs turns)]
    (when (= i (+ 1 row.seq))
      (assert (and (= left row.credit) (>= turn.started row.fenced) (= turn.generation (+ row.generation 1))) "invalid handoff")
      (table.insert spans [:lost row.cpu (- row.started zero) (- row.fenced zero) row.generation 0]))
    (local cost (math.min left (- turn.finished turn.started)))
    (set left (- left cost))
    (table.insert spans [(if (<= i row.seq) :before :after) turn.cpu (- turn.started zero)
                         (- turn.finished zero) turn.generation cost]))
  (assert (= (// (+ (* (- cap left) 1000000000) row.hz -1) row.hz) row.charge_ns) "inconsistent ledger")
  (table.insert cases {: title : spans :hz row.hz :answer (or row.total r.null) :credit row.credit
                       :cap row.grant_ns :charge row.charge_ns :asid row.asid :lost row.cpu
                       :resumed (. turns (+ 1 row.seq) :cpu) :retired (not= row.retired 0)}))
(r.render "native/outage.html" {:data (.. "const cases = " (r.json cases) ";")})
