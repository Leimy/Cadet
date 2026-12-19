package body Mapping with SPARK_Mode is
   procedure Build (T : out Tables; Base, Domain : Word) is
      First : constant Word := (case Domain is
                                  when 2 => 14, when 3 => 17, when others => 11);
      L1 : constant Natural := Natural (Base / 2 ** 30 mod Entries);
      L2 : constant Natural := Entries + Natural (Base / 2 ** 21 mod Entries);
      L3 : constant Natural := 2 * Entries + Natural (Base / Page_Size mod Entries);
      Attr : Word;
   begin
      --  Reuse the original code, EL0 text and kernel mappings.
      Pages.Build (T, Base, 0);
      T (L1) := Base + (First + 1) * Page_Size + 3;
      T (L2) := Base + (First + 2) * Page_Size + 3;
      for P in 8 .. 19 loop
         if P > 10 then
            Attr := Flags (10, 0);
         elsif Domain = 0 or Domain = Word (P - 7) then
            Attr := Flags (8, 0);
         else
            Attr := 0;
         end if;
         T (L3 + P) := (if Attr = 0 then 0 else (Base + Word (P) * Page_Size) or Attr);
      end loop;
   end Build;
end Mapping;
