package body Fuel is
   use Credit;
   function Open_Grant (Index : Slot; Amount, Epoch : Word) return Word is
      Money : Book renames Books (Index);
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
   end Open_Grant;

   -- Single-context fixtures still use the original interface.
   function Deposit (Amount, Epoch : Word) return Word is
     (Open_Grant (0, Amount, Epoch));
   Money : Book renames Books (0);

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

   function Close_Grant (Index : Slot; Elapsed : Word) return Word is
      B : Book renames Books (Index);
      Left : Word;
      OK : Boolean;
   begin
      Charge (B, Direct, Elapsed);
      Left := B.Left (Direct);
      Revoke (B, B.Epoch, OK);
      if not OK or else B.Left (Root) /= Left then
         return Word'Last;
      end if;
      B.Left (Root) := 0;
      B.Left (Spent) := 0;
      return Left;
   end Close_Grant;
end Fuel;
