(local p (require :host.probe))
(local f (require :host.fixture))
(local l (require :host.ledger))
(fn inspect [dir guest phase]
  (local q (l.inspect dir guest))
  (local waiting (q "SELECT epoch,actor FROM receipt_wait WHERE done=0"))
  (local kept (q "SELECT epoch,ref FROM deposit_receipts ORDER BY epoch,ref"))
  (if (or (= phase :start) (= phase :offline))
      (assert (and (= waiting "1|bob\n") (= kept "1|\n1|friday\n")))
      (= phase :limit) (assert (and (= 33 (p.count waiting "\n")) (= 34 (p.count kept "\n"))))
      (assert (= "" kept (q "SELECT 1 FROM receipt_wait")))))
(fn interrupt [dir]
  (local db (.. dir "/sponsors.sqlite"))
  (l.sql db "CREATE TRIGGER interrupt BEFORE DELETE ON deposit_receipts BEGIN SELECT raise(ABORT,'interrupted release'); END" true)
  ;; The receipt adapter reports abort by exit status. Check the rows below.
  (l.abort db nil :ack :demo 100 :friday 1 :bob 2)
  (l.sql db "DROP TRIGGER interrupt" true)
  (inspect dir false :offline)
  (print "PASS aborted final acknowledgement rolled back"))
(fn upgrade [db]
  (l.sql db "CREATE TABLE funding(sponsor TEXT,ref TEXT,ns INTEGER,PRIMARY KEY(sponsor,ref));
             INSERT INTO funding VALUES('demo','old',10000000);" true)
  (l.store db :fund :demo 20 :new)
  (l.store db :compact :demo 1)
  (l.store db :ack :demo 20 :new 1 :user 2)
  (local status (p.run (l.command db :receipt-status :demo 1)))
  (p.same (icollect [v (string.gmatch status "%S+")] v) ["14" "1" "0" "0"])
  (fn receipt [] (p.run (l.command db :receipt :demo 10 :old 1)))
  (assert (string.find (receipt) "outcome=committed"))
  (l.store db :forget-receipts :demo 1)
  (assert (string.find (receipt) "outcome=unknown"))
  (print "PASS legacy evidence survives upgrade"))
(fn capacity [db]
  (for [i 0 255]
    (assert (= "1" (l.store db :track :demo 1 (.. "item" i) 1 (.. "actor" (// i 32))))))
  (assert (= "2" (l.store db :fund :demo 1 :blocked "--receipt" 1 :other)))
  (assert (= "status=ok" (l.store db :fund :demo 1 :item0 "--receipt" 1 :actor0)))
  (assert (= "item0\n256\n" (l.sql db "SELECT ref FROM funding; SELECT count(*) FROM receipt_wait")))
  (print "PASS full ledger admitted only a registered request"))
(fn race [db]
  (for [e 1 8]
    (each [_ actor (ipairs [:ada :bob])] (l.store db :fund :demo 1 :same "--receipt" e actor))
    (local [a b] (l.race [(l.command db :ack :demo 1 :same e :ada 2)
                          (l.command db :ack :demo 1 :same e :bob 2)
                          (l.command db :compact :demo e)]))
    (assert (or (and (= a "5") (or (= b "5") (= b "6"))) (and (= b "5") (= a "6"))))
    (assert (= (.. "0\n0\n" (* e 1000000) "\n")
               (l.sql db "SELECT count(*) FROM receipt_wait; SELECT count(*) FROM deposit_receipts;
                          SELECT funded_ns FROM balances"))))
  (print "PASS concurrent acknowledgements and cut, one credit per generation"))
(f.temporary
  (fn [tmp]
    (each [_ backend (ipairs [:host :sql])]
      (local dir (f.mkdir (.. tmp "/" backend)))
      (each [_ phase (ipairs [:start :offline :resume :limit :release])]
        (f.repl dir "spaces/acknowledge.fnl" {:BOOK backend :CADET_PHASE phase})
        (inspect dir (= backend :sql) phase)
        (when (and (= backend :host) (= phase :offline)) (interrupt dir))))
    (upgrade (.. tmp "/legacy.sqlite"))
    (race (.. tmp "/race.sqlite"))
    (capacity (.. tmp "/bounded.sqlite"))))
