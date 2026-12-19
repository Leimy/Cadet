package body Accounts with SPARK_Mode is
   procedure Reserve (L : in out Ledger; Amount : Word; OK : out Boolean) is
   begin
      OK := L.Held = 0 and Amount > 0 and L.A > Amount;
      if OK then
         L.A := L.A - Amount;
         L.Held := Amount;
      end if;
   end Reserve;

   procedure Charge (L : in out Ledger; For_A : Boolean; Ticks : Word) is
   begin
      if For_A then
         L.A := L.A - Word'Min (Ticks, L.A);
      else
         L.B := L.B - Word'Min (Ticks, L.B);
      end if;
   end Charge;

   procedure Settle (L : in out Ledger; Elapsed : Word) is
      Cost : constant Word := Word'Min (Elapsed, L.Held);
   begin
      L.A := L.A + (L.Held - Cost);
      L.Paid := L.Paid + Cost;
      L.Held := 0;
   end Settle;
end Accounts;
