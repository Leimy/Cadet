;; One order from a disconnected wallet to the Station's dispatch manifest.
(assert (not (. arg 1)) "run without arguments on disposable local guests")
(local f (require :warehouse.fixture))
(local inv (require :warehouse.inventory))
(local t (require :display.harness))
(local {: rpc} (require :net.rpc))
(fn edit [d forms]
  (t.edit d.root d (.. "(local s ((. (require :linda.tuples) :open) c :shared))
(fn lost [op ...]
  (local (ok err) (pcall op ...))
  (assert (and (not ok) (err:find \"UDP pending\")) err))
" forms)))
(fn expect [status result]
  (assert (= status result.status) (.. status " expected, got " result.status))
  result)

(f.run (fn [station boot]
  (var sid nil)
  (var owner nil)
  (station (fn [cold]
    (set sid cold.space)
    (boot true (fn [d]
      (local w (inv.open d sid))
      (expect :lost (w.allocate 1 40 true))
      (d.crash)))))
  (station (fn [cold]
    (assert (= sid cold.space))
    (boot true (fn [d]
      (local w (inv.open d sid))
      (set owner (. (expect :applied (w.allocate 1 40)) :holder))
      (assert (= 40 (. (w.stock) :held)))))))
  ;; No Station, no network. Lose the committed sale before the clerk sees it.
  (boot false (fn [d]
    (local sell ((. (inv.open d sid) :clerk) 1))
    (local send d.collection)
    (set d.collection (fn [packet]
      (local reply (send packet))
      (assert (and (= 3 (string.unpack "<I8" packet 81))
                   (= 0 (string.unpack "<I8" reply)) (= 0 (string.unpack "<I8" reply 9))))
      (d.crash)
      (error "lost sale receipt")))
    (local (ok err) (pcall sell 1 35))
    (assert (and (not ok) d.crashed (err:find "lost sale receipt")))))
  (boot false (fn [d]
    (local w (inv.open d sid))
    (local sell (w.clerk 1))
    (expect :duplicate (sell 1 35))
    (expect :short (sell 2 6))
    (assert (= 35 (. (expect :applied (w.seal 1)) :items 1)))
    (d.crash)
    (print "PASS offline sale and seal survived lost allocation and sale receipts")))

  ;; Each cut image freezes *inside* the Station after committing, before sending.
  (fn cut [revision work]
    (station (fn [cold]
      (assert (and (= sid cold.space) (= (math.max 0 (- revision 1)) cold.cursor)))
      (boot true (fn [d]
        (work d)
        (local counts (d.peer.counts))
        (assert (= (. counts.tx 1) (+ 1 (. counts.rx 1))))
        (d.crash)))) revision))
  (fn settle [d]
    (local w (inv.open d sid))
    (local stock (w.stock))
    (assert (and (= 40 stock.held) (= 0 stock.sold) (= 1 stock.epoch)))
    (expect :conflict (inv.station d sid 2 owner 1 0 35 nil [34]))
    (local (ok err) (pcall w.settle 1))
    (assert (and (not ok) (err:find "blocked")) err))
  (cut 0 settle)
  (cut 1 settle)
  (cut 2 (fn [d]
    (local w (inv.open d sid))
    (expect :conflict (inv.station d sid 2 owner 1 0 35 nil [20 15]))
    (expect :duplicate (w.settle 1))
    (assert (= :empty (. (w.balance) :phase)))
    (assert (= :managed (rpc d (.. "commit " sid " 1 1 order-1-1 1-1 erase !"))))
    (edit d "(local job (s.inspect :order-1-1))
(assert (and (= job.phase :ready) (= 35 (. job.tuple 3))))
(lost s.reserve [:pick :east s.int] :sol)")))
  (cut 3 (fn [d]
    (edit d "(local held (s.inspect :order-1-1))
(assert (and (= :sol held.worker) (= 2 held.revision) (not (s.reserve [:pick :east s.int] :nia))))
(lost s.handoff held :nia)")))
  (cut 4 (fn [d]
    (assert (= :stale (rpc d (.. "ticket " sid " finish 2 order-1-1 sol sol spacked_seast_i35_i4"))))
    (edit d "(local held (s.inspect :order-1-1))
(assert (and (= :nia held.worker) (= 3 held.revision)))
(local (bad why) (s.finish held [:packed :east 34 4]))
(assert (and (not bad) (= :conflict why)))
(local [_ depot qty] held.tuple)
(lost s.finish held [:packed depot qty (// (+ qty 9) 10)])")))
  (cut 5 (fn [d]
    (assert (= "duplicate 4" (rpc d (.. "ticket " sid " finish 3 order-1-1 nia nia spacked_seast_i35_i4"))))
    (edit d "(local done (s.inspect :order-1-1))
(assert (and (= 4 done.revision) (= :done done.phase) (not done.tracking)))
(lost s.ship done)")))
  (station (fn [cold]
    (assert (and (= sid cold.space) (= 5 cold.cursor)))
    (fn retry [d]
      (edit d "(local manifest (s.manifest))
(local order manifest.order-1-1)
(assert (and (= 5 order.tracking) (= 35 (. order.tuple 3)) (= 4 (. order.tuple 4))))
(assert (= 1 (accumulate [n 0 _ (pairs (s.jobs))] (+ n 1))))
(local (receipt status) (s.ship order))
(assert (and (= :duplicate status) (= 5 receipt.tracking)))"))
    (boot true retry true)
    (boot true (fn [d]
      (retry d)
      (expect :stale (inv.wallet d sid 3 owner 1 1 35))
      (expect :duplicate (inv.station d sid 2 owner 1 0 35 nil [35]))
      (assert (= :managed (rpc d (.. "commit " sid " 5 5 dispatch-order-1-1 1-5 erase !"))))
      (local w (inv.open d sid))
      (local stock (w.stock))
      (assert (and (= 35 stock.sold) (= 0 stock.held) (= 5 (. (f.manage :status) :cursor))))
      (print "PASS 35 sold, 65 free, one order, four cartons, one dispatch, both senders got tracking 5")
      ;; Exercise a nontrivial batch and reuse local sale numbers in a new epoch.
      (expect :applied (w.allocate 2 10))
      (local sell (w.clerk 2))
      (expect :applied (sell 1 4))
      (expect :applied (sell 2 6))
      (expect :applied (w.settle 2))
      (expect :stale (inv.station d sid 2 owner 1 0 35 nil [35]))
      (edit d "(local jobs (s.jobs))
(assert (and (= 5 jobs.order-1-1.tracking) (= 4 (. jobs.order-2-1.tuple 3))
             (= 6 (. jobs.order-2-2.tuple 3))))")
      (print "PASS separate batch kept two sales distinct, delayed first settlement fenced")))))))
