;; Interleave scan lines across tiles to spread the expensive interior.
;; Only a tile number and an integer escape-time sum cross the network.
(local tiles 6)
(fn compute [first stride]
  (var sum 0)
  (for [j first 719 stride]
    (local cy (- (/ j 360.0) 1.0))
    (for [i 0 959]
      (local cx (- (/ i 360.0) 2.0))
      (var (x y n) (values 0.0 0.0 0))
      (while (and (< n 600) (<= (+ (* x x) (* y y)) 4.0))
        (set (x y) (values (+ (- (* x x) (* y y)) cx) (+ (* 2.0 x y) cy)))
        (set n (+ n 1)))
      (set sum (+ sum n))))
  sum)
(fn produce [c]
  (c.fork :shared :queue)
  (local q ((. (require :linda.tuples) :open) c :queue))
  (local keys [])
  (for [i 0 (- tiles 1)] (table.insert keys (q.out [:tile i])))
  (local results (c.merge :queue keys))
  (each [_ k (ipairs keys)] (assert (string.match (. results k) "^stored "))))
(fn worker [c who]
  (local s ((. (require :linda.tuples) :open) c :shared))
  (var more true)
  (while more
    (local (job status) (s.reserve [:tile s.int] who))
    (if job
        (let [i (. job.tuple 2)
              total (compute i tiles)]
          (assert (s.finish job [:result i total])))
        (= status :missing) (set more false)
        (assert (= status :stale) status))))
(fn reduce [c reference workers]
  (local s ((. (require :linda.tuples) :open) c :shared))
  (local seen {})
  (local counts {})
  (var total 0)
  (each [_ job (pairs (s.jobs))]
    (local [tag i sum] job.tuple)
    (assert (and (= job.phase :done) (= tag :result) (<= 0 i (- tiles 1)) (not (. seen i))))
    (tset seen i true)
    (tset counts job.worker (+ 1 (or (. counts job.worker) 0)))
    (set total (+ total sum)))
  (for [i 0 (- tiles 1)] (assert (. seen i)))
  (assert (= reference total))
  (assert (= workers (accumulate [n 0 _ (pairs counts)] (+ n 1))))
  (each [who count (pairs counts)] (print who count "tiles"))
  (print "PASS all six tiles exactly once, escape sum" total))
{: compute : produce : worker : reduce}
