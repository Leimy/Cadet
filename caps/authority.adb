package body Authority with SPARK_Mode is
   procedure Give (T : in out Table; Source, Dest : Slot) is
      H : constant Handle := T.Service (Source);
   begin
      T.Caller (Dest) := (H.Group, H.Seen, True, False, False);
   end Give;

   procedure Revoke (T : in out Table; Source : Slot) is
      G : constant Gate := T.Service (Source).Group;
   begin
      if T.Current (G) in 0 | Word'Last then
         T.Current (G) := 0;
      else
         T.Current (G) := T.Current (G) + 1;
      end if;
   end Revoke;
end Authority;
