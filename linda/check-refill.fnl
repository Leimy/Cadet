;; A refill spans the interval between a lane's previous finish and its
;; next start. Count only strict crossings in the same guest's 100 us bins.
(local h (require :host))
(local p (require :host.probe))
(fn page [lane] (// (- lane 1) 4))
(fn compare [dir]
  (local report (h.json (p.read (.. dir "/Workers.json"))))
  (var (total concurrent siblings tiles) (values 0 0 0 0))
  (each [_ name (ipairs [:local :peer])]
    (when (. report name)
      (local trace (. report name :trace))
      (local last {})
      (each [_ [_ lane start finish] (ipairs trace)]
        (set tiles (+ 1 tiles))
        (local prev (. last lane))
        (when prev
          (assert (<= prev start finish))
          (set total (+ total 1))
          (var (crossing shared) (values false false))
          (each [_ [_ other lo hi] (ipairs trace)]
            (when (and (not= other lane) (< lo prev) (< start hi))
              (set crossing true)
              (when (= (page lane) (page other)) (set shared true))))
          (when crossing (set concurrent (+ concurrent 1)))
          (when shared (set siblings (+ siblings 1))))
        (tset last lane finish))))
  (assert (= tiles 240))
  (p.printf "%s  %d/%d refills while another tile ran, %d with a sibling on the same page"
            dir concurrent total siblings)
  concurrent)
(local [before after] arg)
(assert (and before after) "supply the wave and independent run directories")
(assert (= (compare before) 0) "unexpected overlap in wave control")
(assert (> (compare after) 0) "no independent refill observed")
