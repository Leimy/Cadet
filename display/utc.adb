with Clock_Face;
with Space_Station; use Space_Station;
with Canvas; use Canvas;
procedure UTC with SPARK_Mode, Global => (In_Out => Memory) is
   procedure Draw is new Clock_Face (UTC => True);
   Primary : constant RGB := 16#91DDFF#;
   P : Picture;
   C : Client;
   Inputs : Directory;
   Sample : Binding;
   Ticket : Word;
   T : Integer range 0 .. 86_399;
begin
   Start (C);
   Offer (C, "utc", "s", "UTC seconds since midnight");
   loop
      Next_Frame (C, Inputs, Ticket);
      -- The bound source supplies Unix seconds. Midnight UTC starts
      -- another 86,400 second day regardless of the local time zone.
      Sample := Find (Inputs, Key ("epoch"));
      exit when Sample.Name = Missing.Name;
      T := Integer (Sample.Value mod 86_400);
      Draw (P, T);
      -- Keep the two faces distinguishable even at UTC+00.
      Box (P, 170, 10,  3, 13, Primary);
      Box (P, 179, 10,  3, 13, Primary);
      Box (P, 170, 21, 12,  3, Primary);
      Box (P, 186, 10, 13,  3, Primary);
      Box (P, 191, 10,  3, 14, Primary);
      Box (P, 203, 10, 12,  3, Primary);
      Box (P, 203, 10,  3, 14, Primary);
      Box (P, 203, 21, 12,  3, Primary);
      Emit (Ticket, Word (T));
      Publish (P, Ticket);
   end loop;
end UTC;
