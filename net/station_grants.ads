--  One durable row per actor. The first three rows belong to :interface,
--  the last to :service. Balances are in ns, never machine-specific ticks.
package Station_Grants with Pure, SPARK_Mode is
   type Word is mod 2 ** 64 with Size => 64;
   type Account is record
      Funded, Spent, Lost, Held, Count : Word;
   end record with Convention => C;
   Limit : constant Word := 2 ** 60;
   Quantum : constant Word := 250_000_000;
   Boot : constant Word := 1;
   Renew : constant Word := 2;
   Close : constant Word := 3;
   function Valid (A : Account) return Boolean is
     (A.Funded <= Limit and A.Spent <= Limit and A.Lost <= Limit and
      A.Held <= Quantum and A.Count <= Limit and
      A.Spent + A.Lost + A.Held <= A.Funded);
   --  On boot, outstanding holds have no trustworthy retirement receipt.
   --  A renewal requires an exhausted grant. Close returns unused credit.
   procedure Apply (A : in out Account; Op, Charge, Amount : Word; OK : out Word)
     with Export, Convention => C, External_Name => "station_grant", Global => null,
       Post => (if OK = 0 then A = A'Old else
          Valid (A) and A.Funded >= A'Old.Funded and
          A.Lost = A'Old.Lost + (if Op = Boot then A'Old.Held else 0) and
          A.Spent = A'Old.Spent + (if Op = Boot then 0 else Charge) and
          (if Op = Close then A.Held = 0 and A.Count = A'Old.Count
           else A.Held = Amount and A.Count = A'Old.Count + 1 and
             (if Op = Renew then Charge = A'Old.Held)));
end Station_Grants;
