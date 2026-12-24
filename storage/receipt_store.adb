with System; use System;
package body Receipt_Store with SPARK_Mode is
   Nul : constant Character := Character'Val (0);
   --  Imported SQLite primitives are the trusted storage boundary.
   function Exec (DB : Address; SQL : String; Callback, Context, Error : Address := Null_Address)
                  return Integer with Import, Convention => C, External_Name => "sqlite3_exec";
   function Prepare (DB : Address; SQL : String; Size : Integer; Stmt : out Address; Tail : Address)
                     return Integer with Import, Side_Effects, Convention => C, External_Name => "sqlite3_prepare_v2";
   function Bind_Text (S : Address; I : Integer; V : Name; N : Integer; Free : Address)
                       return Integer with Import, Convention => C, External_Name => "sqlite3_bind_text";
   function Bind_Num (S : Address; I : Integer; V : Word)
                      return Integer with Import, Convention => C, External_Name => "sqlite3_bind_int64";
   function Step (S : Address) return Integer with Import, Convention => C, External_Name => "sqlite3_step";
   function Finish (S : Address) return Integer with Import, Convention => C, External_Name => "sqlite3_finalize";
   function Num (S : Address; I : Integer) return Word with Import, Convention => C, External_Name => "sqlite3_column_int64";
   function Text (S : Address; I : Integer) return Address with Import, Convention => C, External_Name => "sqlite3_column_text";
   function Bytes (S : Address; I : Integer) return Integer with Import, Convention => C, External_Name => "sqlite3_column_bytes";
   function Copy (Dest : in out Name; Source : Address; N : Word) return Address
     with Import, Side_Effects, Convention => C, External_Name => "memcpy";

   --  A cut is one unit of evidence. Never delete a single name while its
   --  marker survives: that would turn a committed outcome into a negative.
   --  The epoch change runs these triggers inside the ordinary transaction,
   --  including cuts made by the already-running desktop worker.
   Schema : constant String :=
     "CREATE TABLE IF NOT EXISTS receipt_wait(" &
     "sponsor TEXT,epoch INTEGER,actor TEXT,ref TEXT,ms INTEGER,done INTEGER DEFAULT 0," &
     "PRIMARY KEY(sponsor,epoch,actor,ref,ms)) WITHOUT ROWID;" &
     "CREATE TRIGGER IF NOT EXISTS protect_receipts BEFORE DELETE ON deposit_receipts " &
     "WHEN EXISTS(SELECT 1 FROM receipt_wait WHERE sponsor=OLD.sponsor AND epoch=OLD.epoch AND actor<>'' AND done=0) " &
     "BEGIN SELECT raise(ABORT,'unacknowledged deposits'); END;" &
     "CREATE TRIGGER IF NOT EXISTS release_wait AFTER DELETE ON deposit_receipts WHEN OLD.ref='' " &
     "BEGIN DELETE FROM receipt_wait WHERE sponsor=OLD.sponsor AND epoch=OLD.epoch; END;";
   --  Untracked old archives require the old operator reconciliation. Keep
   --  only the latest unclaimed empty cut for legacy negative lookups.
   Sweep : constant String :=
     " BEGIN DELETE FROM deposit_receipts WHERE (sponsor,epoch) IN (" &
     "SELECT w.sponsor,w.epoch FROM receipt_wait w JOIN receipt_epochs e USING(sponsor) " &
     "WHERE w.epoch<e.current_epoch GROUP BY w.sponsor,w.epoch HAVING min(w.done)=1);" &
     "DELETE FROM deposit_receipts WHERE ref='' AND epoch+1<" &
     "(SELECT current_epoch FROM receipt_epochs e WHERE e.sponsor=deposit_receipts.sponsor) " &
     "AND NOT EXISTS(SELECT 1 FROM deposit_receipts d WHERE d.sponsor=deposit_receipts.sponsor " &
     "AND d.epoch=deposit_receipts.epoch AND d.ref<>'') AND NOT EXISTS(SELECT 1 FROM receipt_wait w " &
     "WHERE w.sponsor=deposit_receipts.sponsor AND w.epoch=deposit_receipts.epoch); END;";
   Mac : constant String :=
     "CREATE TABLE IF NOT EXISTS display_epochs(sponsor TEXT PRIMARY KEY,epoch INTEGER NOT NULL CHECK(epoch>0));" &
     "CREATE TABLE IF NOT EXISTS funding(sponsor TEXT NOT NULL,ref TEXT NOT NULL,ns INTEGER NOT NULL CHECK(ns>0)," &
     "PRIMARY KEY(sponsor,ref)) WITHOUT ROWID;" &
     "CREATE VIEW IF NOT EXISTS receipt_epochs AS SELECT sponsor,epoch current_epoch FROM display_epochs;" &
     "CREATE VIEW IF NOT EXISTS receipt_live AS SELECT sponsor,ref,ns FROM funding;" &
     "CREATE TRIGGER IF NOT EXISTS first_cut AFTER INSERT ON display_epochs" & Sweep &
     "CREATE TRIGGER IF NOT EXISTS next_cut AFTER UPDATE ON display_epochs" & Sweep & Nul;
   Native : constant String :=
     "CREATE VIEW IF NOT EXISTS receipt_epochs AS SELECT payer sponsor,epoch current_epoch FROM epochs;" &
     "CREATE VIEW IF NOT EXISTS receipt_live AS SELECT payer sponsor,ref,ns FROM deposits;" &
     "CREATE TRIGGER IF NOT EXISTS first_cut AFTER INSERT ON epochs" & Sweep &
     "CREATE TRIGGER IF NOT EXISTS next_cut AFTER UPDATE ON epochs" & Sweep & Nul;
   Setup : constant String :=
     "BEGIN IMMEDIATE;CREATE TABLE IF NOT EXISTS deposit_receipts(" &
     "sponsor TEXT,epoch INTEGER CHECK(epoch>0),ref TEXT,ns INTEGER NOT NULL," &
     "CHECK((ref='' AND ns=0) OR (ref<>'' AND ns>0)),PRIMARY KEY(sponsor,epoch,ref)) WITHOUT ROWID;" &
     Schema & Nul;
   --  Upgrading an open generation: old names have no known depositor.
   --  One reserved, non-actor row prevents an automatic release. Only
   --  the legacy owner operation can clear it after the real waiters ACK.
   Preserve : constant String :=
     "INSERT OR IGNORE INTO receipt_wait(sponsor,epoch,actor,ref,ms) " &
     "SELECT l.sponsor,coalesce(e.current_epoch,1),'','',0 FROM receipt_live l " &
     "LEFT JOIN receipt_epochs e USING(sponsor) WHERE l.ref<>'' AND NOT EXISTS(" &
     "SELECT 1 FROM receipt_wait w WHERE w.sponsor=l.sponsor AND w.epoch=coalesce(e.current_epoch,1) " &
     "AND w.ref=l.ref AND w.ms*1000000=l.ns)" & Nul;
   Start : constant String := "BEGIN IMMEDIATE" & Nul;
   Commit : constant String := "COMMIT" & Nul;
   Rollback : constant String := "ROLLBACK" & Nul;

   function Install (DB : Address; Guest : Boolean) return Boolean is
      Ignored : Integer;
   begin
      if Exec (DB, Setup) = 0 and then
        Exec (DB, (if Guest then Native else Mac)) = 0 and then
        Exec (DB, Preserve) = 0 and then
        Exec (DB, Commit) = 0 then
         return True;
      end if;
      Ignored := Exec (DB, Rollback);
      return False;
   end Install;

   function Valid (V : Name) return Boolean is
   begin
      if V (1) not in 'a' .. 'z' then return False; end if;
      for I in 2 .. 41 loop
         if V (I) = Nul then return True; end if;
         if V (I) not in 'a' .. 'z' | '0' .. '9' | '-' then return False; end if;
      end loop;
      return False;
   end Valid;

   procedure Run (DB : Address; Q : Request; R : out Reply) is
      S : Address := Null_Address;
      Ok : Boolean := True;
      Current, Outstanding, Prior, Sealed, Actual, Mine, Total : Word;
      Owned, Done : Boolean;
      Ignored : Integer;

      --  All SQL is fixed. Names and quantities go through bound parameters.
      procedure Query (SQL : String; Columns : Integer; Read : Boolean := True) is
         Code : Integer;
      begin
         Code := Prepare (DB, SQL, SQL'Length, S, Null_Address);
         Ok := Code = 0 and then Bind_Text (S, 1, Q.Payer, -1, Null_Address) = 0
           and then (Columns < 2 or else Bind_Num (S, 2, Q.Epoch) = 0)
           and then (Columns < 3 or else Bind_Text (S, 3, Q.Actor, -1, Null_Address) = 0)
           and then (Columns < 4 or else Bind_Text (S, 4, Q.Ref, -1, Null_Address) = 0)
           and then (Columns < 5 or else Bind_Num (S, 5, Q.Ms) = 0)
           and then Step (S) = (if Read then 100 else 101);
      end Query;

      procedure Finalize is
         Code : constant Integer := Finish (S);
      begin
         S := Null_Address;
         Ok := Ok and Code = 0;
      end Finalize;

      procedure Transition is
         N : Integer;
         P : Address;
         Decision : Result;
      begin
         if Q.Op = Summary then
            --  Report counts, never other actors' names or requests.
            Query ("SELECT count(nullif(actor,'')),count(DISTINCT nullif(actor,''))," &
              "exists(SELECT 1 FROM receipt_wait WHERE sponsor=?1 AND epoch=?2 AND actor='') OR " &
              "(exists(SELECT 1 FROM deposit_receipts WHERE sponsor=?1 AND epoch=?2 AND ref<>'') " &
              "AND NOT exists(SELECT 1 FROM receipt_wait WHERE sponsor=?1 AND epoch=?2)) " &
              "FROM receipt_wait WHERE sponsor=?1 AND epoch=?2 AND done=0", 2);
            if not Ok then return; end if;
            R.Pending := Num (S, 0);
            R.Ms := Num (S, 1);  --  second counter in the private reply
            R.Epoch := Q.Epoch;
            R.Status := (if Num (S, 2) = 1 then Legacy_Counts else Counts);
            return;
         end if;
         if Q.Op = Inspect then
            Query ("SELECT (SELECT count(*) FROM receipt_wait WHERE sponsor=?1 AND actor=?3 AND done=0)," &
              "coalesce(ref,''),epoch,ms FROM (SELECT 1) LEFT JOIN (SELECT ref,epoch,ms FROM receipt_wait " &
              "WHERE sponsor=?1 AND actor=?3 AND done=0 ORDER BY epoch,ref,ms LIMIT 1) ON 1", 3);
            if not Ok then return; end if;
            R.Pending := Num (S, 0);
            N := Bytes (S, 1);
            P := Text (S, 1);
            if N not in 0 .. 40 or else P = Null_Address then return; end if;
            P := Copy (R.Ref, P, Word (N));
            if P = Null_Address then return; end if;
            R.Epoch := Num (S, 2);
            R.Ms := Num (S, 3);
            R.Status := Proceed;
            return;
         end if;
         Query ("SELECT coalesce((SELECT current_epoch FROM receipt_epochs WHERE sponsor=?1),1)," &
           "count(*),count(nullif(actor,'')) FROM receipt_wait WHERE sponsor=?1 AND epoch=?2 AND done=0", 2);
         if not Ok then return; end if;
         Current := Num (S, 0);
         Outstanding := Num (S, (if Q.Op = Forget then 2 else 1));
         R.Epoch := Current;
         Finalize;
         if not Ok then return; end if;
         if Q.Op = Forget then
            R.Status := (if Outstanding = 0 then Proceed else Waiting);
            return;
         end if;
         Query ("SELECT count(*),coalesce(sum(actor=?3),0)," &
           "coalesce(max(CASE WHEN sponsor=?1 AND epoch=?2 AND actor=?3 AND ref=?4 AND ms=?5 THEN done+1 END),0)" &
           " FROM receipt_wait WHERE actor<>''", 5);
         if not Ok then return; end if;
         Total := Num (S, 0);
         Mine := Num (S, 1);
         Owned := Num (S, 2) > 0;
         Done := Num (S, 2) = 2;
         Finalize;
         if not Ok then return; end if;
         if Q.Op in Submit | Track then
            Decision := Admit (Current, Q.Epoch, Mine, Total, Owned);
            if Decision = Registered then
               Query ("INSERT INTO receipt_wait(sponsor,epoch,actor,ref,ms) VALUES(?1,?2,?3,?4,?5)", 5, False);
               if not Ok then return; end if;
            end if;
            R.Status := Decision;
            return;
         end if;
         if Q.Epoch = Current then
            Query ("SELECT coalesce(max(ns),0) FROM receipt_live WHERE sponsor=?1 AND ref=?4", 4);
            if not Ok then return; end if;
            Sealed := 0;
         else
            Query ("SELECT coalesce(max(CASE WHEN ref=?4 THEN ns END),0),coalesce(max(ref=''),0)" &
              " FROM deposit_receipts WHERE sponsor=?1 AND epoch=?2", 4);
            if not Ok then return; end if;
            Sealed := Num (S, 1);
         end if;
         Prior := Num (S, 0);
         Finalize;
         if not Ok then return; end if;
         Actual := Outcome (Current, Q.Epoch, Sealed, Prior, Q.Ms * 1_000_000);
         Decision := Confirm (Current, Q.Epoch, Actual, Q.Expected, Outstanding, Owned, Done);
         if Decision in Acknowledged | Reclaimed then
            Query ("UPDATE receipt_wait SET done=1 WHERE sponsor=?1 AND epoch=?2 AND actor=?3 " &
              "AND ref=?4 AND ms=?5 AND done=0", 5, False);
            Finalize;
            if not Ok then return; end if;
            if Decision = Reclaimed then
               Query ("DELETE FROM deposit_receipts WHERE sponsor=?1 AND epoch=?2", 2, False);
               if not Ok then return; end if;
            end if;
         end if;
         R.Status := Decision;
      end Transition;
   begin
      R := (others => <>);
      if not Valid (Q.Payer) or else not Valid (Q.Actor) or else
        (Q.Op /= Inspect and Q.Epoch not in 1 .. Last_Epoch) or else
        (Q.Op in Submit | Track | Acknowledge and then
         (not Valid (Q.Ref) or Q.Ms not in 1 .. 1_000_000_000)) then return; end if;
      if Exec (DB, Start) /= 0 then return; end if;
      Transition;
      Finalize;
      if not Ok or else R.Status = Failed or else Exec (DB, Commit) /= 0 then
         Ignored := Exec (DB, Rollback);
         R := (others => <>);
      end if;
   end Run;
end Receipt_Store;
