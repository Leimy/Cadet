with Service;
package body Claims with SPARK_Mode is
   function Propose (S, Actor, Control, Account, Seen : Word) return Word is
   begin
      if not Allowed (S, Actor, Control, Account, Seen) then return 0; end if;
      -- The installed template and its entire one-shot credit are inseparable.
      if Actor = 2 then
         return (Epoch + 1) * 2**32 + 2 * 2**24 + 4 * 65536 + 2;
      end if;
      return (Epoch + 1) * 2**32 + 4 * 2**24 + 2 * 256 + 3;
   end Propose;

   procedure Build (T : out Tables; Base : Word) is
      L3 : constant := 2 * Entries + 128;
   begin
      Service.Recovery (T, Base);
      T (1) := Base + 181 * Page_Size + 3;
      T (Entries) := Base + 182 * Page_Size + 3;
      for I in 179 .. 182 loop
         T (L3 + I) := 0;
      end loop;
      T (L3 + 183) := (Base + 183 * Page_Size) or
        Leaf or User or PXN or Non_Global or UXN;
   end Build;
end Claims;
