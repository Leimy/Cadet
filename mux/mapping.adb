package body Mapping with SPARK_Mode is
   procedure Build (T : out Tables; Base, Domain : Word) is
      First : constant Word := 14 + (if Domain = 0 then 0 else 3 * (Domain - 1));
      L2 : constant Natural := Entries + Natural (Base / 2 ** 21 mod Entries);
      L3 : constant Natural := 2 * Entries + Natural (Base / Page_Size mod Entries);
      Attr : Word;
   begin
      Pages.Build (T, Base, 0);
      T (0) := Base + 29 * Page_Size + 3;
      T (1) := Base + (First + 1) * Page_Size + 3;
      T (L2) := Base + (First + 2) * Page_Size + 3;
      for P in 0 .. 29 loop
         if P <= 2 then
            Attr := Flags (0, 0);
         elsif P = 3 then
            Attr := Flags (2, 0);
         elsif P <= 8 then
            Attr := Flags (3, 0);
         elsif P > 13 then
            Attr := Flags (10, 0);
         elsif Domain = 0 or Domain = Word (P - 8) then
            Attr := Flags (8, 0);
         else
            Attr := 0;
         end if;
         T (L3 + P) := (if Attr = 0 then 0 else (Base + Word (P) * Page_Size) or Attr);
      end loop;
   end Build;
end Mapping;
