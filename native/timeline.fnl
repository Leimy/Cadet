;; Inspect a ledger from either a group of eight clerks or a stolen turn.
(local r (require :host.report))
(local runs (r.query "SELECT a.id,r.boot,a.hz,a.grant_ns,a.charge_ns,a.total,r.asid,a.sponsor,a.space
  FROM attempts a JOIN native_runs r ON r.attempt=a.id
  WHERE (a.space GLOB '@job[1-8]' OR a.space='@rescued') AND a.state='published' ORDER BY a.space"))
(local first (. runs 1))
(local rescue (and (= 1 (length runs)) (= first.space "@rescued")))
(assert (or rescue (= 8 (length runs))) "expected eight clerks or the rescued clerk")
(fn has [name] (r.first (.. "SELECT 1 FROM sqlite_master WHERE name='" name "'")))
(local boot (string.format "%d" first.boot))
(local topo (and (has :native_boots) (r.first (.. "SELECT cpus FROM native_boots WHERE boot=" boot))))
(local cpus (or (and topo topo.cpus) 4))
(local claims (has :native_claims))
(local samples (has :policy_decisions))
(local policies {})
(when (has :slice_policies)
  (each [_ row (ipairs (r.query (.. "SELECT r.attempt AS epoch,r.activated AS at,r.live,a.sponsor,r.calls,
      a.charge_ns AS charge,hex(p.source) AS source,p.rate/2 AS scope
      FROM policy_runs r JOIN attempts a ON a.id=r.attempt JOIN programs p USING(space,revision)
      WHERE r.boot=" boot " ORDER BY r.activated")))]
    (local bytes (string.gsub row.source ".." (fn [x] (string.char (tonumber x 16)))))
    (set row.name (assert (string.match bytes "%S+" (+ 5 (string.unpack "<I4" bytes)))))
    (set row.source nil)
    (set row.cpu (if (= row.scope 0) r.null (- row.scope 1)))
    (set row.scope nil)
    (set row.charge (or row.charge r.null))
    (tset policies row.epoch row)))
(when (has :policy_stops)
  (each [_ x (ipairs (r.query (.. "SELECT f.attempt,f.successor,f.failed_at,f.last_ticks,p.units,r.status
    FROM policy_stops f JOIN policy_runs r USING(attempt)
    JOIN attempts a ON a.id=f.attempt JOIN programs p USING(space,revision) WHERE r.boot=" boot)))]
    (local row (. policies x.attempt))
    (set row.stop x.status) (set row.elapsed x.last_ticks) (set row.limit x.units)
    (local successor (. policies x.successor))
    (when successor (set successor.at x.failed_at) (set successor.promoted true))))
(when samples
  (each [_ x (ipairs (r.query (.. "SELECT s.attempt,s.started FROM policy_stop_samples s
    JOIN policy_runs r USING(attempt) WHERE r.boot=" boot)))]
    (tset policies x.attempt :failedStart x.started)))
(local jobs [])
(local used {})
(var latest 0)
(each [_ row (ipairs runs)]
  (assert (and (= row.boot first.boot) (= row.hz first.hz)) "mixed boots")
  (fn select-rows [fields source]
    (r.query (.. "SELECT " fields " FROM " source " WHERE attempt=" row.id " ORDER BY seq")))
  (local slices [])
  (var ticks 0)
  (each [_ x (ipairs (select-rows "cpu,started,finished" :native_slices))]
    (table.insert slices [x.cpu x.started x.finished])
    (set ticks (+ ticks (- x.finished x.started))))
  (assert (and (> (length slices) 0) (= (// (+ (* ticks 1000000000) row.hz -1) row.hz) row.charge_ns))
          "slice log and ledger disagree")
  (local finish (. slices (length slices) 3))
  (set latest (math.max latest finish))
  (local issued (fcollect [i 1 (length slices)] 0))
  (local decisions (fcollect [i 1 (length slices)] r.null))
  (local attempts {})
  (when (next policies)
    (each [_ x (ipairs (select-rows "seq,policy" :slice_policies))]
      (tset issued (+ 1 x.seq) x.policy) (tset used x.policy true)))
  (when samples
    (each [_ x (ipairs (select-rows "seq,started,finished" :policy_decisions))]
      (tset decisions (+ 1 x.seq) [x.started x.finished])))
  (when claims
    (each [_ x (ipairs (select-rows "seq,source,generation,queued_at,miss_mask" :native_claims))]
      (local losers (fcollect [i 0 (- cpus 1)] (when (not= 0 (band x.miss_mask (lshift 1 i))) i)))
      (tset attempts (tostring x.seq) {:src x.source :gen x.generation :queued x.queued_at : losers})))
  (table.insert jobs {: issued :claims attempts : decisions :sponsor row.sponsor :asid row.asid
                      :answer row.total : slices :cap (/ row.grant_ns 1e6) :bill (/ row.charge_ns 1e6)
                      :wait (/ (* (- finish (. slices 1 2) ticks) 1000) row.hz)}))
(local active [])
(each [epoch row (pairs policies)]
  (when (or (. used epoch) (and row.failedStart (not= row.cpu r.null) (<= row.failedStart latest)))
    (when row.promoted
      (set row.live 0)
      (each [_ j (ipairs jobs)]
        (when (and (<= (. j.slices 1 2) row.at) (< row.at (. j.slices (length j.slices) 3)))
          (set row.live (+ 1 row.live)))))
    (table.insert active row)))
(table.sort active (fn [a b] (< a.at b.at)))
(r.render "native/timeline.html"
  {:title (if rescue "Stealing a queued turn" (.. "Eight clerks on " cpus " CPUs"))
   :intro (if rescue "Select a turn to inspect its queue, running CPU and rejected claims. Gold edges mark steals."
              "Each block is one measured turn. Pick a sponsor to follow its clerk across CPUs.")
   :data (.. "const policies = " (r.json active) ";\nconst cpus = " cpus ";\nconst hz = " first.hz
             ", jobs = " (r.json jobs) ";")})
