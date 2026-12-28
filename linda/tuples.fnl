;; Small Linda vocabulary over a named Cadet Space. The journal owns the
;; tuples. Only the wait queue lives in this Fennel process.
(local any {})
(local int {})
(local prefix "tuple-")
(fn check [fields pattern]
  (assert (and (= :table (type fields)) (> (length fields) 0)) "expected a nonempty vector")
  (each [k v (pairs fields)]
    (assert (and (= :integer (math.type k)) (<= 1 k (length fields))) "expected a vector")
    (assert (or (= :integer (math.type v))
                (and (= :string (type v)) (v:match "^[%w%-]+$"))
                (and pattern (or (= v any) (= v int))))
            "use integers or word tokens with optional hyphens"))
  (for [i 1 (length fields)] (assert (. fields i) "missing tuple field")))
(fn encode [fields]
  (check fields false)
  ;; Tag the fields so the token "35" stays distinct from the integer 35.
  (table.concat (icollect [_ v (ipairs fields)] (.. (if (= :string (type v)) "s" "i") v)) "_"))
(fn decode [text]
  (local fields (icollect [part (text:gmatch "[^_]+")]
                  (let [v (part:sub 2)] (if (= "i" (part:sub 1 1)) (assert (math.tointeger v)) v))))
  (assert (= text (encode fields)) "invalid tuple record")
  fields)
(fn matches [pattern tuple]
  (and (= (length pattern) (length tuple))
       (accumulate [ok true i v (ipairs pattern)]
         (and ok (or (= any v) (= v (. tuple i))
                     (and (= int v) (= :integer (math.type (. tuple i)))))))))

(fn open [c name]
  (local t {: any : int})
  (var running false)
  (local ready [])
  (local waiting [])
  (fn t.out [tuple]
    ;; A cursor never goes backwards on compaction. Equal tuples get
    ;; distinct identities, even if two copies exist at the same time.
    (local info (c.info name))
    (var n (+ 1 info.cursor))
    (while (c.get name (.. prefix n)) (set n (+ n 1)))
    (local key (.. prefix n))
    (c.put name key (encode tuple))
    (for [i (length waiting) 1 -1]
      (local w (. waiting i))
      (when (matches w.pattern tuple)
        (table.remove waiting i)
        (table.insert ready w.thread)))
    key)
  (fn find [pattern]
    (check pattern true)
    (var (found id) (values nil nil))
    (each [key text (pairs (c.show name)) &until found]
      ;; Managed warehouse orders need a revision, use inspect/reserve.
      (when (key:match "^tuple%-%d+$")
        (local tuple (decode text))
        (when (matches pattern tuple) (set (found id) (values tuple key)))))
    (values found id))
  (fn probe [pattern consume block]
    (var (tuple key) (find pattern))
    (while (and block (not tuple))
      (assert running "no match outside t.run, use t.rdp or t.inp at the prompt")
      (coroutine.yield pattern)
      ;; Another woken worker may have consumed it first.
      (set (tuple key) (find pattern)))
    (when (and tuple consume) (c.remove name key))
    tuple)
  (fn t.rdp [p] (probe p false false))
  (fn t.inp [p] (probe p true false))
  (fn t.rd [p] (probe p false true))
  (fn t.in [p] (probe p true true))

  ;; One-shot removal. Use reserve for crash recovery. Return the ticket after a
  ;; fresh removal at the parent. "already" can mean somebody else won.
  (fn t.claim [pattern]
    (local info (c.info name))
    (assert (and info.parent (= info.cursor info.forkedAt)) "claim from a fresh fork")
    (local (tuple key) (find pattern))
    (when tuple
      (c.remove name key)
      (local result (. (c.merge name [key]) key))
      (values (and (result:match "^stored %d+$") tuple) result)))
  ;; Recoverable Station jobs. The supervisor moves a specific observed
  ;; ticket. The old holder never refreshes its revision on a retry.
  (fn tickets []
    (assert c.ticket-view "open the desktop with a Station connection")
    (c.ticket-view name))
  (fn unpack-job [job]
    (local fields (decode job.value))
    (when (= job.phase :held) (assert (= :working (table.remove fields 1))))
    (set job.tuple fields)
    (set job.value nil)
    job)
  (fn t.jobs []
    (collect [key job (pairs (tickets))] key (unpack-job job)))
  (fn t.inspect [key]
    (local job (. (tickets) key))
    (and job (unpack-job job)))
  (fn update [op job worker ?result]
    (local (status rev) (c.ticket-step name op job worker (if ?result (encode ?result) "-")))
    (if rev
        (values {:space job.space :key job.key :revision rev : worker
                 :phase (if ?result :done :held) :tuple (or ?result job.tuple)} status)
        (values nil status)))
  ;; A cached match is only a proposal. A concurrent winner invalidates
  ;; this exact revision, even if the tuple is later replaced in place.
  (fn t.try-reserve [job worker]
    (assert (= :ready job.phase))
    (update :take job worker))
  (fn t.reserve [pattern worker]
    (check pattern true)
    (var found nil)
    (each [_ job (pairs (tickets)) &until found]
      (when (and (= :ready job.phase) (matches pattern (. (unpack-job job) :tuple)))
        (set found job)))
    (if found (t.try-reserve found worker) (values nil :missing)))
  ;; Each pair contains the observed job and either the target worker
  ;; (take/move) or the result tuple (finish). Never refresh a revision.
  (fn t.batch [op proposals]
    (local items
      (icollect [_ [job target] (ipairs proposals)]
        (do (assert (= job.phase (if (= op :take) :ready :held)))
            (if (= op :finish) {: job :worker job.worker :data (encode target)}
                {: job :worker target}))))
    (local replies (c.ticket-batch name op items))
    (each [i receipt (ipairs replies)]
      (when receipt.revision
        (local {: job : worker} (. items i))
        (set receipt.job {:space job.space :key job.key :revision receipt.revision : worker
                          :phase (if (= op :finish) :done :held)
                          :tuple (if (= op :finish) (. proposals i 2) job.tuple)})))
    replies)
  (fn t.handoff [job worker]
    (assert (= :held job.phase))
    (update :move job worker))
  (fn t.finish [job result]
    (assert (and (= :held job.phase) result))
    (update :finish job job.worker result))

  ;; The Space and ticket identify the order. The Station checks the
  ;; completed revision, packer and contents before issuing a tracking ID.
  (fn t.ship [job]
    (assert (= job.phase :done) "ship a completed ticket")
    (local (status tracking) (c.ticket-step name :ship job job.worker (encode job.tuple)))
    (if tracking
        (values {:space job.space :key job.key :revision job.revision : tracking} status)
        (values nil status)))
  (fn t.manifest []
    (collect [key job (pairs (t.jobs))] (when job.tracking (values key job))))

  (fn dispatch [jobs]
    (each [_ job (ipairs jobs)] (table.insert ready (coroutine.create job)))
    (while (> (length ready) 0)
      (local thread (table.remove ready 1))
      (local (ok pattern) (coroutine.resume thread))
      (assert ok pattern)
      (when (= :suspended (coroutine.status thread))
        (table.insert waiting {: thread : pattern})))
    (assert (= 0 (length waiting)) "no runnable producer for the remaining patterns"))
  (fn t.run [jobs]
    (assert (not running) "already running")
    (set running true)
    (local (ok err) (pcall dispatch jobs))
    (set running false)
    (each [_ q (ipairs [ready waiting])]
      (while (next q) (table.remove q)))
    (assert ok err))
  t)
{: open}
