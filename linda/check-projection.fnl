;; A fault in the private test relay closes the VM before its first
;; merge reaches the parent. Only the two virtual disks survive.
(local api (require :linda.projections))
(local h (require :host))
(local temp (require :host.temporary))
(local cut {})
(h.private)
(fn mixed [root worker child before count]
  (assert (and (= child.id worker.projection) (= child.parent worker.space)
               (= child.cut 241) (<= 16 count 47) (>= before (+ 241 count))))
  ;; Displace one reservation between the worker crash and the replay.
  (local (key row) (next child.tiles))
  (api.station root
    (fn [state _ read]
      (assert (= before state.cursor))
      (read (fn [rpc]
        (local (a b) (next child.tiles key))
        (local prefix (.. "merge " child.parent " "))
        (assert (= :wrong-child (rpc (.. prefix (string.rep "a" 32) " local 1 1 more 1,2,local1,_KeZ"))))
        (local fragment (.. prefix child.id " local 1 "))
        (local first (.. (key:sub 7) "," row.base ",local1,_KeZ"))
        (assert (= :retry (rpc (.. fragment "2 last " first))))
        (assert (= :staged (rpc (.. fragment "1 more " first))))
        (assert (= :invalid (rpc (.. fragment "2 last " (a:sub 7) "," b.base ",local1,broken"))))
        (assert (= (.. "stored " (+ 1 before))
                   (rpc (.. "batch " child.parent " move " (key:sub 7) "," row.base ",local,peer"))))))))
  (local first (api.merge root child))
  (assert (= :spark first.engine))
  (assert (and (= first.before (+ 1 before)) (= first.after (+ before count))))
  (assert (and (= first.stored (- count 1)) (= first.duplicates 0) (= first.fenced 1)))
  (local retry (api.merge root child))
  (assert (= :spark retry.engine))
  (assert (and (= retry.duplicates first.stored) (= retry.stored 0) (= retry.fenced 1)))
  (assert (= first.after retry.before retry.after))
  (print "PASS SPARK guest crash before merge, reopened child, one displaced ticket, zero recomputation and stable replay" count before retry.after))
(fn test [root ?empty]
  (local worker {:vz true :width 8 :total 8 :image true :resident true :projections (.. root "/projections")})
  (fn worker.observe [frame]
    (when (= (frame:sub 80 85) "merge ") (error cut)))
  (local before
    (api.station root
      (fn [state connect read status]
        (set worker.space state.space)
        (read (fn [rpc]
          (for [i 1 240]
            (assert (= (.. "stored " i)
                       (rpc (.. "commit " state.space " " (- i 1) " " (- i 1) " tuple-" i
                                " 0-0 seed-" i " srect_i" (- i 1))))))
          (assert (= "stored 241" (rpc (.. "commit " state.space " 240 240 image 0-0 layout mandelbrot_640_480_32_40_row_ocean62"))))))
        (local (ok why) (pcall connect worker (fn [_ _ policy]
                                                (policy.run 3)
                                                (when ?empty (error cut))
                                                (policy.run 4))))
        (assert (and (not ok) (= why cut)) why)
        (. (status) :cursor))))
  (local links (api.children root))
  (assert (and (= links.local worker.projection) (not links.peer)))
  ;; A local-only parent must fail before opening a network connection.
  (local (ok reason) (pcall api.remote "unused.invalid" root))
  (assert (and (not ok) (string.find (tostring reason) "parent has no registered peer projection")))
  (local child (api.mount worker.disk-root))
  (api.station worker.disk-root
    (fn [state _ read]
      (assert (= child.head state.cursor))
      (read (fn [rpc]
        (assert (= :read-only (rpc (.. "commit " child.id " " child.head " " child.head " other 0-0 bad sx"))))))))
  (local count (- child.head 1))
  (if ?empty
      (let [r (api.merge root child)]
        (assert (and (= :spark r.engine) (= before r.before r.after 241)
                     (= 0 count r.stored r.duplicates r.fenced r.rendered r.merges)))
        (print "PASS SPARK recovery of an empty projection after READY"))
      (mixed root worker child before count)))
(temp (fn [root] (test root true)))
(temp test)
