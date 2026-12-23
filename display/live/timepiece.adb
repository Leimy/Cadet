with Clock_Face;
with Space_Station; use Space_Station;
with Canvas; use Canvas;
procedure Timepiece with SPARK_Mode, Global => (In_Out => Memory) is
   procedure Draw is new Clock_Face (UTC => False);
   P : Picture;
   C : Client;
   Inputs : Directory;
   Sample : Binding;
   Ticket : Word;
   T : Integer range 0 .. 86_399;
begin
   Start (C);
   Offer (C, "time", "s", "Local seconds since midnight");
   loop
      Next_Frame (C, Inputs, Ticket);
      Sample := Find (Inputs, Key ("seconds"));
      exit when Sample.Name = Missing.Name;
      T := Integer (Sample.Value mod 86_400);
      Draw (P, T);
      Emit (Ticket, Word (T));
      Publish (P, Ticket);
   end loop;
end Timepiece;
