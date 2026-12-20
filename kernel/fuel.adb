package body Fuel is
   use Credit;
   -- CPU 0 alone owns the book. Only the sponsor can offer a new deposit.
   function Deposit (Amount, Epoch : Word) return Word is
      OK : Boolean;
   begin
      if not Valid (Money) or else Money.Open or else Money.Epoch /= Epoch
        or else Money.Left (Root) /= 0
      then
         return 0;
      end if;
      if Amount not in 1 .. Ticks'Last - Total (Money) then
         return 0;
      end if;
      Money.Left (Root) := Amount;
      Issue (Money, Amount, OK);
      return (if OK then Money.Left (Direct) else 0);
   end Deposit;

   function Debit (Elapsed : Word) return Word is
   begin
      Charge (Money, Direct, Elapsed);
      return Money.Left (Direct);
   end Debit;

   function Refund return Word is
      OK : Boolean;
   begin
      Revoke (Money, Money.Epoch, OK);
      return (if OK then Money.Left (Root) else Word'Last);
   end Refund;

   -- Live requests have independent sponsors. Settle the old account
   -- before accepting a new deposit, retaining the monotonically rising epoch.
   function Finish return Word is
      Left : constant Word := Refund;
   begin
      if Left /= Word'Last then
         Money.Left (Root) := 0;
         Money.Left (Spent) := 0;
      end if;
      return Left;
   end Finish;
end Fuel;
