with Canvas; use Canvas;
with Space_Station; use Space_Station;

-- Run with ./display/terminal.sh --program display/sketch.adb
procedure Sketch with SPARK_Mode, No_Return, Global => (In_Out => Memory) is
   Me : Client;
   Inputs : Directory;
   Ticket : Word;
   Picture : Canvas.Picture;
   Sun : constant RGB := 16#FFB650#;
   X, Y : Integer;
   Distance : Integer range 0 .. 160;
begin
   Start (Me);
   Offer (Me, "sun-x", "px", "Sun position from the left");
   loop
      Next_Frame (Me, Inputs, Ticket);
      X := 32 + Integer (Read (Inputs, "frame") mod 320);
      Distance := abs (X - 192);
      Y := 48 + Distance * Distance / 300;
      Clear (Picture, 16#232549#);
      Disc (Picture, X, Y, 18, Sun);
      Box (Picture, 0, 152, 384, 88, 16#23536C#);
      for I in 1 .. 8 loop
         Box (Picture, X - 2*I, 146 + 9*I, 4*I, 3, Sun);
      end loop;
      Emit (Ticket, Word (X));
      Publish (Picture, Ticket);
   end loop;
end Sketch;
