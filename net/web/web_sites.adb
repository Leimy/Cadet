package body Web_Sites with SPARK_Mode is
   procedure Publish (S : in out State; P : Packet; Revision : Word; Accepted : out Word) is
      Page : Snapshot := Blank;
   begin
      Accepted := 0;
      if P.N not in 1 .. Page.HTML'Length or Revision <= S.Pages (S.Head).Revision then
         return;
      end if;
      Page.Revision := Revision;
      Page.Length := P.N;
      for I in 1 .. P.N loop
         Page.HTML (I) := Character'Val (P.B (I - 1));
      end loop;
      --  Only this actor reads or writes the pool. No other request
      --  runs between choosing the cell, filling it and switching Head.
      for I in Cell loop
         if not Held (S, I) then
            S.Pages (I) := Page;
            S.Head := I;
            Accepted := Page.Revision;
            return;
         end if;
      end loop;
   end Publish;
end Web_Sites;
