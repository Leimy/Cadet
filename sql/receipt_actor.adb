with Reconciliation; use Reconciliation;
package body Receipt_Actor with SPARK_Mode is
   procedure Legacy (DB : System.Address; Input : access Envelope; Output : access Response)
     with Import, Convention => C, External_Name => "ledger_transaction";
   Installed : Boolean := False;
   procedure Book (DB : System.Address; Input : access Envelope; Output : access Response) is
      Q : Request := (Submit, Input.Payer, Input.Actor, Input.Ref, Input.Epoch, Input.Ms, Committed);
      R : Reply;
   begin
      if not Installed then
         declare
            --  An inventory read creates the underlying private book.
            Init : aliased Envelope := (19, 0, Empty, Empty, 0, 0, Empty, 0);
            Answer : aliased Response := (0, 0, 0, 0, 0, Empty);
            Init_Ptr : access Envelope := Init'Access;
            Answer_Ptr : access Response := Answer'Access;
         begin
            Legacy (DB, Init_Ptr, Answer_Ptr);
            Installed := Answer_Ptr.Status = 0 and then Install (DB, True);
            if not Installed then Output.Status := 7; return; end if;
         end;
      end if;
      if Input.Slot not in 6 | 20 | 23 then
         Legacy (DB, Input, Output);
         return;
      end if;
      if Input.Slot = 6 then Q.Epoch := 1; Q.Actor := Owner; end if;
      if Q.Actor (1) = Character'Val (0) then Q.Actor := Owner; end if;
      if Input.Slot = 23 then
         case Input.Target is
            when 0 => Q.Op := Forget; Q.Actor := Owner;
            when 1 => Q.Op := Inspect;
            when 2 .. 4 => Q.Op := Acknowledge; Q.Expected := Input.Target;
            when 5 => Q.Op := Track;
            when 6 => Q.Op := Summary; Q.Actor := Owner;
            when others => Output.Status := 7; return;
         end case;
      end if;
      Run (DB, Q, R);
      if R.Status = Failed then
         Output.Status := 7;
      elsif (Q.Op = Submit and R.Status in Registered | Proceed | Closed)
        or else (Q.Op = Forget and R.Status = Proceed) then
         Legacy (DB, Input, Output);
      else
         --  Older credit clients (especially slot 6, with no suffix)
         --  must never mistake denied admission for a successful credit.
         Output.Status :=
           (if R.Status = Waiting then 6
            elsif Q.Op = Submit and R.Status = Receipt_Full then 17
            elsif Q.Op = Submit and R.Status = Ahead then 13
            else 0);
         Output.Epoch := R.Epoch;
         Output.Code := Result'Pos (R.Status);
         Output.Count := R.Pending;
         Output.Ms := R.Ms;
         Output.Ref := R.Ref;
      end if;
   end Book;
end Receipt_Actor;
