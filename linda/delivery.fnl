;; Private transport state. Pixels, lineage and ticket authority live in
;; the guest Spaces. A marker can trigger a retry, never authorize a tile.
(local h (require :host))
(local p (require :host.probe))
(local report (require :host.report))
(fn id [x] (and (= :string (type x)) (= 32 (length x)) (x:match "^[a-f0-9]+$")))
(fn read [root name]
  (local file (.. root "/" name))
  (local (kind n private) (h.info file))
  (when kind
    (assert (and (= kind :file) private (< n 4096)) "invalid delivery record")
    (local row (h.json (p.read file)))
    (assert (and (id row.space) (id row.projection) (not= row.space row.projection)))
    row))
(fn save [root name row]
  (assert (and (id row.space) (id row.projection) (not= row.space row.projection)))
  (local dest (.. root "/" name))
  (local tmp (.. dest ".new"))
  (when (h.info tmp) (assert (os.remove tmp)))
  (p.write tmp (report.json row))
  (h.sync tmp)
  (assert (os.rename tmp dest))
  (h.sync root))
(fn same [a b]
  (and a b (= a.space b.space) (= a.projection b.projection)))
;; The worker writes before READY. Even a zero-row child is replayable.
(fn offer [dir job]
  (local row (read dir :delivery))
  (when (same job row) row.state))
(fn mark [dir job state]
  (when (= state :settled) (assert (= :pending (offer dir job))))
  (save dir :delivery {:space job.space :projection job.projection : state}))
;; The desktop records the binding before GO. Hold the per-image lock
;; across receipt persistence and the final paired acknowledgement.
(fn enroll [root host space projection]
  (local job {: host : space : projection})
  (assert (not (read root :peer.pending)))
  (save root :peer.pending job)
  ;; The queue contains only a wakeup. launchd never supplies a path,
  ;; pairing or child ID. The durable marker is authoritative for retry.
  (local base (.. (os.getenv :HOME) "/Library/Application Support/Cadet"))
  (local queue (.. base "/Station/Queue"))
  (when (and (= (root:match "^(.+)/m%-%w+$") (.. base "/Images"))
             (= :dir (h.info queue)))
    (with-open [wake (h.lock (.. queue "/scan") true)] (h.sync queue)))
  job)
(fn record [root job result]
  (assert (and (= result.projection job.projection) (same job (read root :peer.pending))))
  (save root :peer.receipt
        {:host job.host :space job.space :projection job.projection :stored result.stored
         :duplicates result.duplicates :fenced result.fenced :rendered result.tiles
         :charge result.charge :before result.before :after result.after :pid result.pid}))
(fn retire [root job]
  (assert (and (same job (read root :peer.pending)) (same job (read root :peer.receipt)))
          "missing matching publication receipt")
  (assert (os.remove (.. root "/peer.pending")))
  (h.sync root))
{: id : read : same : mark : offer : enroll : record : retire}
