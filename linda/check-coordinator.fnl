;; Exercise the actual guest policy with a scripted Station. Make a
;; slow peer win during observation, pagination and the move transaction.
(local run (require :linda.coordinator))
(local p (require :host.probe))
(local space (string.rep "a" 32))
(var (head elapsed scans) (values 240 0 0))
(var running nil)
(var done false)
(fn split [text sep] (icollect [word (text:gmatch (.. "[^" sep "]+"))] word))
(fn page [cut after]
  (when (and (= cut 717) (= after 483))
    (set head 718))
  (if (and (> after 0) (not= cut head))
      :retry
      (let [rows [(.. space " " head)]
            seed (= head 240)
            start (if (= after 0) (- head 239) (+ after 1))]
        (when (and (= cut head) (= after 0)) (set scans (+ 1 scans)))
        (for [rev start (math.min head (+ start 2))]
          (local k (if seed rev (- rev 240)))
          (local key (if (> k 240) (- k 240) k))
          (local payload
            (if seed (.. "seed-" key " stile_i" (- key 1))
                (<= rev 480) (.. "ticket-take-" key "-none-peer" key " sworking_stile_i" (- key 1))
                (.. "ticket-finish-1-peer1-peer1 sresult_i" (- key 1) "_i1")))
          (table.insert rows (.. rev " tuple-" key " " payload)))
        (table.concat rows ";"))))
(fn query [body]
  (local [op a b rows] (split body " "))
  (if (= op :read) (page (tonumber a) (tonumber b))
      (= b :take) (string.rep :closed 8 ";")
      (= b :move)
      (do
        (assert (and (= head 718) (= elapsed 1525) (= scans 2)))
        (assert (= rows "239,479,peer239,local1;240,480,peer240,local2"))
        ;; First lane closed. Preserve lane two's name when compacting.
        (set head 720)
        "closed;stored 720")
      (= b :finish)
      (do (assert (= rows "240,720,local2,sresult_i239_i123"))
          (set head 721)
          "stored 721")
      (error body)))
(fn wait [ms]
  (set elapsed (+ elapsed ms))
  (when (= elapsed 25) (set head 717)))
(fn launch [tiles]
  (assert (and (not running) (not done)))
  (p.same tiles [239])
  (set running true))
(fn join [] (assert running) (set running false) [123])
(local stop {})
(fn finish [moved]
  (p.same moved [240])
  (assert (and (= head 721) (not running)))
  (set done true)
  (error stop))
(local (ok why) (pcall run {:width 8 :total 40 : space : split : query : launch : join
                            :sleep_ms wait :ready (fn [] (set head 716)) :done finish
                            :natural tonumber :check assert :split_wave 0}))
(assert (and (not ok) (= why stop) done) why)
(print "PASS progress resets timeout, snapshot retry, mixed move receipts and exact finish revision")

;; Run the actual image reader to its ready boundary. A chunk spanning
;; panels must split exactly, even at the last slot of the second page.
(fn snapshot [fault]
  (local cut 281)
  (local images [])
  (fn read [body]
    (local (revision cursor) (body:match "^read (%d+) (%d+)$"))
    (local after (tonumber cursor))
    (assert (= (tonumber revision) (if (= after 0) 0 cut)))
    (local changed (and (= fault :changed) (> after 241)))
    (local result [(.. space " " (if changed (+ cut 1) cut))])
    (for [i (+ 1 after) (math.min (+ 3 after) cut)]
      (if (<= i 240) (table.insert result (.. i " tuple-" i " seed-" i " srect_i" (- i 1)))
          (= i 241) (table.insert result "241 image layout rays_640_480_32_40_row_orbit62_2_8_10_8_256_256_pages")
          (let [index (- i 241)
                first (+ (* 13 (- index 1)) 1)
                last (math.min (if (= fault :short) 511 512) (+ first 12))
                codes (fcollect [n first last] n)]
            (table.insert result (.. i " objects-" (if (= fault :wrong) 1 index)
                                     " part-" index " " (table.concat codes "_"))))))
    (table.concat result ";"))
  (local (finished reason) (pcall run {:width 32 :total 40 : space : split :query read
                                      :scene (fn [panel] (table.insert images panel))
                                      :ready (fn [] (error stop)) :natural tonumber :check assert :split_wave 3}))
  (assert (not finished))
  (if fault (assert (and (not= reason stop) (= 0 (length images))))
      (do (assert (and (= reason stop) (= 2 (length images))) reason)
          (each [i panel (ipairs images)]
            (assert (and (= 258 (length panel)) (= (. panel 1) (if (= i 1) 2 10)) (= (. panel 2) 8)))
            (for [j 1 256] (assert (= (. panel (+ 2 j)) (+ (* (- i 1) 256) j))))))))
(snapshot false)
(snapshot :changed)
(snapshot :wrong)
(snapshot :short)
(print "PASS pinned scene read, cross-panel chunk, changed cut, wrong key and missing last object")
