package body Grants with SPARK_Mode is
   procedure Assign (Rule : in out Access_Rule; Who, Recipient, Recipient_Owner : Word;
                     Index : Slot; Add : Boolean; Reply : out Status) is
   begin
      Reply := Denied;
      if Who /= 0 and Who = Rule.Owner
        and (if Recipient = 0 then not Add else Recipient_Owner = Who)
      then
         if not Add then Rule.Runners := Nobody; end if;
         Rule.Runners (Index) := Recipient;
         Reply := OK;
      end if;
   end Assign;

   procedure Split (Parent : in out Grant; R : Request;
                    Child : out Grant; Reply : out Status) is
   begin
      Reply := Check (Parent, R);
      if Reply = OK then
         pragma Assert (R.Mask <= Rights'Last);
         Child := (R.Mask, R.Spare, R.Amount);
         Parent.Left := Parent.Left - R.Amount;
         Parent.Free := Parent.Free - R.Spare - 1;
      else
         Child := Empty;
      end if;
   end Split;

   procedure Charge (G : in out Grant; Elapsed : Word) is
   begin
      G.Left := G.Left - Word'Min (Elapsed, G.Left);
   end Charge;

   procedure Account (G : in out Grant; W : in out Window;
                      Now, Elapsed : Word; Bill : out Word) is
   begin
      Bill := Elapsed;
      if W.Period /= 0 then
         if W.Deadline = 0 then W.Deadline := Now - Elapsed + W.Period; end if;
         if Now >= W.Deadline then
            Bill := Word'Min (Elapsed, (Now - W.Deadline) mod W.Period);
            W.Deadline := Now - (Now - W.Deadline) mod W.Period + W.Period;
            G.Left := W.Allowance;
         end if;
      end if;
      Charge (G, Bill);
   end Account;

   procedure Reclaim (Parent, Child : in out Grant) is
   begin
      Parent.Left := Parent.Left + Child.Left;
      Parent.Free := Parent.Free + Child.Free + 1;
      Child := Empty;
   end Reclaim;
end Grants;
