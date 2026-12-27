(local p (require :host.probe))
(local f (require :host.fixture))
(local l (require :host.ledger))
(local host (require :host))
(fn lost [db guest]
  (if guest
      (with-open [c (host.spawn (l.command db :sql f.mode 4))]
        (assert (c:ready 20000))
        (assert (= 4 (string.unpack "<I8" (c:read 32) 25)))
        (fn credit [ref]
          (string.pack "<I8I8c41c41xxxxxxI8c56" 20 100 "lost" ref 1 ""))
        ;; Deliberately never read the replies. Only Friday is complete.
        (c:send (.. (credit :friday) (string.sub (credit :tuesday) 1 -2)))
        (c:finish)
        (assert (= 0 (c:wait 20))))
      (do
        (with-open [c (host.spawn (l.command db :fund :lost 100 :friday "--receipt" 1))]
          (assert (= 0 (c:wait 10))))
        (l.sql db "CREATE TRIGGER stop_credit BEFORE INSERT ON funding
                   WHEN NEW.ref='tuesday' BEGIN SELECT raise(ABORT,'lost credit'); END" true)
        (l.abort db "lost credit" :fund :lost 100 :tuesday "--receipt" 1)
        (l.sql db "DROP TRIGGER stop_credit" true))))
(fn inspect [dir guest start]
  (local q (l.inspect dir guest))
  (local key (if guest :payer :sponsor))
  (local rows (.. "SELECT ref,ns FROM " (if guest :deposits :funding) " WHERE " key "="))
  (assert (= "friday|7000000\n" (q (.. rows "'other'"))))
  (assert (= (if start "|100000000\nfriday|40000000\n" "|140000000\n") (q (.. rows "'time' ORDER BY ref"))))
  (assert (= (if start "2\n" "3\n")
             (q (.. "SELECT epoch FROM " (if guest :epochs :display_epochs) " WHERE " key "='time'"))))
  (fn evidence [name] (q (.. "SELECT epoch,ref,ns FROM deposit_receipts WHERE sponsor='" name "' ORDER BY epoch,ref")))
  (local one "1||0\n1|friday|100000000\n")
  (local two "2||0\n2|friday|40000000\n")
  (assert (= (evidence :time) (if start one (.. one two))))
  (assert (= (evidence :lost) (if start (.. one two) two))))
(fn legacy [db]
  (l.sql db "CREATE TABLE display_epochs(sponsor TEXT PRIMARY KEY,epoch INTEGER);
             CREATE TABLE funding(sponsor TEXT,ref TEXT,ns INTEGER,PRIMARY KEY(sponsor,ref));
             INSERT INTO display_epochs VALUES('time',2);
             INSERT INTO funding VALUES('time','',100000000),('time','friday',100000000);" true)
  (local before (p.read db))
  (each [epoch status (ipairs [:unknown :committed])]
    (local reply (p.run (l.command db :receipt :time 100 :friday epoch)))
    (assert (string.find reply (.. "outcome=" status) 1 true)))
  (assert (= before (p.read db)))
  (print "PASS legacy lookup returned unknown without modifying the database"))
(fn rollback [dir db]
  (l.sql db "CREATE TRIGGER stop_cut BEFORE UPDATE ON display_epochs BEGIN SELECT raise(ABORT,'interrupted cut'); END" true)
  (l.abort db "interrupted cut" :compact :time 2)
  (l.sql db "DROP TRIGGER stop_cut" true)
  (inspect dir false true)
  (print "PASS failed compaction preserved the names, total and generation"))
(fn race [db]
  (local codes (l.race (icollect [_ e (ipairs [3 1 3 2])] (l.command db :fund :time 100 :friday "--receipt" e))))
  (table.sort codes)
  (p.same codes ["status=duplicate" "status=ok" "status=stale" "status=stale"])
  (assert (= "240000000\n" (l.sql db "SELECT funded_ns FROM balances WHERE sponsor='time'")))
  (print "PASS four hosted writers, one new credit, two old generations refused"))
(f.temporary
  (fn [tmp]
    (legacy (.. tmp "/legacy.sqlite"))
    (each [_ backend (ipairs [:host :sql])]
      (local guest (= backend :sql))
      (var saved nil)
      (each [_ phase (ipairs [:start :reopen])]
        (local dir (f.mkdir (.. tmp "/" backend "-" phase)))
        (local db (.. dir (if guest "/sqlite.raw" "/sponsors.sqlite")))
        (if saved (p.write db (p.read saved)) (lost db guest))
        (f.repl dir "spaces/deposits.fnl" {:BOOK backend :CADET_PHASE phase} 40)
        (f.missing (.. dir "/ledger"))
        (inspect dir guest (= phase :start))
        (when (and (not guest) (= phase :start)) (rollback dir db))
        (set saved db))
      (when (not guest) (race saved)))))
