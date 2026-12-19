with Pages; use Pages;
package Service with SPARK_Mode, Pure is
   -- The grant is a ceiling. The excess interrupt latency is measured
   -- separately and cannot debit a different account.
   function Charge (Remaining, Limit, Elapsed : Word) return Word
     with Export, Convention => C, External_Name => "charge_service",
          Global => null,
          Post => Charge'Result <= Remaining and Charge'Result <= Limit
            and Charge'Result <= Elapsed
            and (Charge'Result = Remaining or Charge'Result = Limit
                 or Charge'Result = Elapsed);

   procedure Build (T : out Tables; Base : Word)
     with Export, Convention => C, External_Name => "map_policy",
          Global => null, Pre => Base = 16#4008_0000#,
          Post => (for all I in 0 .. 175 =>
             (((T (2 * Entries + 128 + I) and User) /= 0) = (I >= 33))
             and (if I >= 33 then
                    (T (2 * Entries + 128 + I) and PXN) /= 0
                    and (((T (2 * Entries + 128 + I) and UXN) /= 0) = (I >= 128))
                    and (((T (2 * Entries + 128 + I) and Readonly) /= 0) = (I < 128))));
   -- A single-use grant spans all entries, including short polling calls.
   function Residual (Remaining, Elapsed : Word) return Word
     with Export, Convention => C, External_Name => "residual",
          Global => null,
          Post => Residual'Result <= Remaining
            and (if Remaining > 0 then Residual'Result < Remaining)
            and Residual'Result =
              (if Elapsed >= Remaining then 0
               elsif Elapsed = 0 then Remaining - 1
               else Remaining - Elapsed);

   procedure Recovery (T : out Tables; Base : Word)
     with Export, Convention => C, External_Name => "map_recovery",
          Global => null, Pre => Base = 16#4008_0000#,
          Post => (for all I in 0 .. 179 =>
             (((T (2 * Entries + 128 + I) and User) /= 0) = (I = 3 or I = 179))
             and (if I = 3 then
                    (T (2 * Entries + 128 + I) and (Readonly or UXN)) = Readonly)
             and (if I = 179 then
                    (T (2 * Entries + 128 + I) and (Readonly or UXN)) = UXN));
end Service;
