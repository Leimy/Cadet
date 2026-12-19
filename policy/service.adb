package body Service with SPARK_Mode is
   function Charge (Remaining, Limit, Elapsed : Word) return Word is
     (Word'Min (Remaining, Word'Min (Limit, Elapsed)));

   procedure Build (T : out Tables; Base : Word) is
      L3 : constant := 2 * Entries + 128;
      Attr : Word;
   begin
      for K in Slot loop
         T (K) := 0;
      end loop;
      T (0) := Base + 29 * Page_Size + 3;
      T (1) := Base + 31 * Page_Size + 3;
      T (Entries) := Base + 32 * Page_Size + 3;
      for I in 0 .. 175 loop
         case I is
            when 0 .. 2 => Attr := Leaf or Readonly or UXN;
            when 4 .. 8 => Attr := Leaf or PXN or UXN;
            when 14 .. 29 => Attr := Leaf or Readonly or PXN or UXN;
            when 33 .. 127 => Attr := Leaf or User or PXN or Non_Global or Readonly;
            when 128 .. 175 => Attr := Leaf or User or PXN or Non_Global or UXN;
            when others => Attr := 0;
         end case;
         if Attr /= 0 then
            T (L3 + I) := (Base + Word (I) * Page_Size) or Attr;
         else
            T (L3 + I) := 0;
         end if;
         pragma Loop_Invariant
           (for all J in 0 .. I =>
             (((T (L3 + J) and User) /= 0) = (J >= 33))
             and (if J >= 33 then (T (L3 + J) and PXN) /= 0
                    and (((T (L3 + J) and UXN) /= 0) = (J >= 128))
                    and (((T (L3 + J) and Readonly) /= 0) = (J < 128))));
      end loop;
   end Build;
   function Residual (Remaining, Elapsed : Word) return Word is
     (Remaining - Charge (Remaining, Remaining, Word'Max (1, Elapsed)));

   procedure Recovery (T : out Tables; Base : Word) is
      L3 : constant := 2 * Entries + 128;
      Attr : Word;
   begin
      for K in Slot loop
         T (K) := 0;
      end loop;
      T (0) := Base + 29 * Page_Size + 3;
      T (1) := Base + 177 * Page_Size + 3;
      T (Entries) := Base + 178 * Page_Size + 3;
      for I in 0 .. 179 loop
         case I is
            when 0 .. 2 => Attr := Leaf or Readonly or UXN;
            when 3 => Attr := Leaf or Readonly or User or Non_Global or PXN;
            when 4 .. 8 => Attr := Leaf or PXN or UXN;
            when 14 .. 29 => Attr := Leaf or Readonly or PXN or UXN;
            when 179 => Attr := Leaf or User or PXN or Non_Global or UXN;
            when others => Attr := 0;
         end case;
         T (L3 + I) :=
           (if Attr = 0 then 0 else (Base + Word (I) * Page_Size) or Attr);
         pragma Loop_Invariant
           (for all J in 0 .. I =>
             (((T (L3 + J) and User) /= 0) = (J = 3 or J = 179))
             and (if J = 3 then
                    (T (L3 + J) and (Readonly or UXN)) = Readonly)
             and (if J = 179 then
                    (T (L3 + J) and (Readonly or UXN)) = UXN));
      end loop;
   end Recovery;
end Service;
