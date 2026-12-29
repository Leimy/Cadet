(local api (require :linda.projections))
(local p (require :host.probe))
(local [path action target] arg)
(fn receipt [r]
  (p.printf "%s guest, %d merges, parent revision %d -> %d, %d tiles rendered" (string.upper r.engine) r.merges r.before r.after r.rendered)
  (p.printf "%d stored, %d duplicates, %d superseded" r.stored r.duplicates r.fenced))
(when (= path "--remote")
  (assert (and action target) "usage: --remote HOST PARENT")
  (local result (api.remote action target))
  (p.printf "%s reopened %s in guest %d (standby %d), %d UDP exchanges"
            action result.projection result.pid result.standby result.requests)
  (receipt result)
  (os.exit 0))
(when (= path "--list")
  (local root (api.children (assert action "supply a parent directory")))
  (print "Parent" root.id)
  (each [_ name (ipairs [:local :peer])]
    (when (. root name) (print name (. root name))))
  (os.exit 0))
(local child (api.mount (assert path "supply a child Space directory")))
(p.printf "%s at revision %d, %d tiles from %s at %d (%s)" child.id child.head (- child.head 1)
          child.parent child.cut child.pool)
(if (= action "--merge")
    (receipt (api.merge (assert target "supply the saved parent directory") child))
    action
    (let [row (assert (. child.tiles action) "key outside this projection")]
      (p.printf "%s at %d, parent reservation %d, %s%d" action row.rev row.base child.pool row.lane)
      (print row.value)))
