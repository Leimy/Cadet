package body Pages with SPARK_Mode is
   function Flags (P : Page; Mode : Word) return Word is
   begin
      case P is
         when 0 .. 1 => return Leaf or Readonly or UXN;
         when 2 => return Leaf or Readonly or User or Non_Global or PXN;
         when 3 .. 7 => return Leaf or PXN or UXN;
         when 8 .. 9 =>
            if Mode = 0 or Mode = Word (P - 7) then
               return Leaf or User or Non_Global or PXN or UXN;
            end if;
            return 0;
         when 10 .. 15 => return Leaf or Readonly or PXN or UXN;
      end case;
   end Flags;

   function Descriptor (I : Slot; Base, Mode : Word) return Word is
      L1 : constant Natural := Natural (Base / 2 ** 30 mod Entries);
      L2 : constant Natural := Entries + Natural (Base / 2 ** 21 mod Entries);
      L3 : constant Natural := 2 * Entries + Natural (Base / Page_Size mod Entries);
      Attr : Word;
   begin
      if I = L1 then
         return Root (Base, Mode) + Page_Size + 3;
      elsif I = L2 then
         return Root (Base, Mode) + 2 * Page_Size + 3;
      elsif I in L3 .. L3 + Page'Last then
         Attr := Flags (I - L3, Mode);
         if Attr /= 0 then
            return (Base + Word (I - L3) * Page_Size) or Attr;
         end if;
      end if;
      return 0;
   end Descriptor;

   procedure Build (T : out Tables; Base, Mode : Word) is
   begin
      for I in Slot loop
         T (I) := Descriptor (I, Base, Mode);
         pragma Loop_Invariant
           (for all J in Slot'First .. I => T (J)'Initialized and then T (J) = Descriptor (J, Base, Mode));
      end loop;
   end Build;
end Pages;
