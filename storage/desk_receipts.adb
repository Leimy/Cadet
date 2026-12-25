with Reconciliation; use Reconciliation;
package body Desk_Receipts with SPARK_Mode is
   procedure Check (DB : System.Address; Op, Seen, Ms, Target : Word;
                    Payer, Actor, Ref : access Name; A : out Answer) is
      Q : Request := (Submit, Payer.all, Actor.all, Ref.all, Seen, Ms, Committed);
      R : Reply;
   begin
      A := (Result'Pos (Failed), 0, 0, 0, Empty);
      if Op = 15 then
         if Install (DB, False) then A.Code := 0; end if;
         return;
      elsif Op = 11 then Q.Op := Forget;
      elsif Op = 9 then
         case Target is
            when 1 => Q.Op := Inspect;
            when 2 .. 4 => Q.Op := Acknowledge; Q.Expected := Target;
            when 5 => Q.Op := Track;
            when 6 => Q.Op := Summary;
            when others => return;
         end case;
      elsif Op /= 6 then return;
      end if;
      Run (DB, Q, R);
      A := (Result'Pos (R.Status), R.Epoch, R.Pending, R.Ms, R.Ref);
   end Check;
end Desk_Receipts;
