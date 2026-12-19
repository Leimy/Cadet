with Keel; use Keel;

-- Time units are virtual counter ticks. All rights to spend belong to A or B.
package Accounts with Pure, SPARK_Mode is
   type Ledger is record
      A, B, Held, Paid : Word;
   end record;
   procedure Reserve (L : in out Ledger; Amount : Word; OK : out Boolean)
     with Global => null,
       Post => (OK = (L'Old.Held = 0 and Amount > 0 and L'Old.A > Amount))
         and (if OK then L = (L'Old.A - Amount, L'Old.B, Amount, L'Old.Paid)
              else L = L'Old);

   procedure Charge (L : in out Ledger; For_A : Boolean; Ticks : Word)
     with Global => null, Post =>
       L.Held = L'Old.Held and L.Paid = L'Old.Paid
       and (if For_A then L.B = L'Old.B
              and L.A = L'Old.A - Word'Min (Ticks, L'Old.A)
            else L.A = L'Old.A
              and L.B = L'Old.B - Word'Min (Ticks, L'Old.B));

   --  A cleanup cannot draw from either ordinary balance. A consumed
   --  reservation can never pay or refund twice.
   procedure Settle (L : in out Ledger; Elapsed : Word)
     with Global => null,
       Pre => L.A <= Word'Last - L.Held and L.Paid <= Word'Last - L.Held,
       Post => L.B = L'Old.B and L.Held = 0
         and L.Paid = L'Old.Paid + Word'Min (Elapsed, L'Old.Held)
         and L.A = L'Old.A + (L'Old.Held - Word'Min (Elapsed, L'Old.Held))
         and (if L'Old.Held = 0 then L = L'Old);
end Accounts;
