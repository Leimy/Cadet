with Pages; use Pages;
package Claims with SPARK_Mode, Pure is
   -- One stopped endpoint, failure epoch 2. Two protected eight-slot
   -- namespaces. Selector numbers only have meaning in the current actor.
   type Right is (Empty, Supervise, Fund);
   type Slots is array (1 .. 8) of Right;
   Rights : constant array (2 .. 3) of Slots :=
     (2 => (5 => Supervise, 7 => Fund, others => Empty),
      3 => (6 => Supervise, 8 => Fund, others => Empty));
   Epoch : constant Word := 2;
   -- [epoch:32][installed ms:8][B ms:8][A ms:8][rights:4][winner:4]
   Open : constant Word := Epoch * 2**32 + 4 * 65536 + 2 * 256 + 16#30#;
   Revoked : constant Word := Open - 16#10#;
   function Allowed (S, Actor, Control, Account, Seen : Word) return Boolean is
     (Actor in 2 .. 3 and then Control in 1 .. 8 and then Account in 1 .. 8
      and then Rights (Integer (Actor)) (Integer (Control)) = Supervise
      and then Rights (Integer (Actor)) (Integer (Account)) = Fund
      and then Seen = Epoch
      and then (S = Open or (S = Revoked and Actor = 3)));

   function Balance (S, Actor : Word) return Word is
     ((S / (if Actor = 2 then 256 else 65536)) mod 256);
   function Grant (S : Word) return Word is (S / 2**24 mod 256);
   function Propose (S, Actor, Control, Account, Seen : Word) return Word
     with Export, Convention => C, External_Name => "claim_proposal",
          Global => null,
          Post => (if Allowed (S, Actor, Control, Account, Seen) then
             Propose'Result mod 16 = Actor
             and Propose'Result / 2**32 = Seen + 1
             and Grant (Propose'Result) = Balance (S, Actor)
             and Balance (Propose'Result, Actor) = 0
             and Balance (Propose'Result, 5 - Actor) = Balance (S, 5 - Actor)
             and Grant (Propose'Result) + Balance (Propose'Result, 2)
                  + Balance (Propose'Result, 3) = 6
             else Propose'Result = 0);

   procedure Build (T : out Tables; Base : Word)
     with Export, Convention => C, External_Name => "map_replacement",
          Global => null, Pre => Base = 16#4008_0000#,
          Post => (for all I in 0 .. 183 =>
            (((T (2 * Entries + 128 + I) and User) /= 0) = (I = 3 or I = 183))
            and (if I = 183 then
              (T (2 * Entries + 128 + I) and (Readonly or UXN)) = UXN));
end Claims;
