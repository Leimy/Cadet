package body Guest_Spaces with SPARK_Mode is
   procedure Append (S : in out Space; K : Key; Kind : Action;
                     Stamp : Number; Data : Value)
     with Post => S.Current (K) = (K, Kind, S.Cursor, Stamp, Data)
       and then S.Cursor = S.Cursor'Old + 1
       and then S.Life = S.Life'Old
       and then (for all J in Key => (if J /= K then S.Current (J) = S'Old.Current (J)))
   is
      P : constant Position := Position (S.Cursor mod Capacity);
      Previous : constant Event := S.Log (P);
   begin
      if Previous.Kind /= Vacant then
         S.Base (Previous.Owner) := Previous;
         S.Cut := Previous.Version;
      end if;
      S.Cursor := S.Cursor + 1;
      S.Current (K) := (K, Kind, S.Cursor, Stamp, Data);
      S.Log (P) := S.Current (K);
   end Append;

   procedure Publish (S : in out Space; K : Key; Stamp : Number; Data : Value) is
   begin
      if Accepts (S, K, Stamp) then
         Append (S, K, (if Present (S.Current (K)) then Change else Create), Stamp, Data);
      end if;
   end Publish;

   procedure Advance (S : in out Space; K : Key; Life : Number) is
      Previous : constant Event := S.Current (K);
   begin
      if Life > S.Life (K) then
         S.Life (K) := Life;
         -- A skipped retirement (the receiver was asleep) is still a
         -- withdrawal. Keep the old stamp on the tombstone, never its data.
         if Present (Previous) then
            Append (S, K, Delete, Previous.Stamp, Blank);
         end if;
      end if;
   end Advance;
end Guest_Spaces;
