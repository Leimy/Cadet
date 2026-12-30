;; Only assembly imports may have specification-only coverage.
(local p (require :host.probe))
(local host (require :host))
(local assembly {"Machine.Fresh_Memory" true "Machine.Seal_Image" true "Machine.Wake" true "Machine.Invalidate" true})
(fn check [unit report]
  (assert (and (= report.progress "PROGRESS_PROOF") (= report.stop_reason "STOP_REASON_NONE"))
          (.. "incomplete proof run for " unit))
  (assert (and (not (next report.skip_flow_proof)) (not (next report.skip_proof))) (.. "skipped proof in " unit))
  (var found false)
  (each [id entity (pairs report.entities)]
    (local name entity.name)
    (when (= unit (string.match name "^[^.]+"))
      (when (= name unit) (set found true))
      (local expected (if (. assembly name) :spec :all))
      (assert (= expected (. report.spark id)) (.. name " needs SPARK coverage " expected))))
  (assert found (.. "missing package " unit)))
(each [_ unit (ipairs [:Machine :Grants :Regions :Pages])]
  (local file (.. (or (. arg 1) "build/native/initial/proof/gnatprove") "/" (string.lower unit) ".spark"))
  (check unit (host.json (p.read file))))
(print "PASS privileged SPARK coverage with only the four assembly imports exempt")
