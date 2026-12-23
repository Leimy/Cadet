package body Canvas with SPARK_Mode is
   -- Exclusive upper bounds, 24-bit color and an optional disc flag.
   procedure Append (P : in out Picture; X, Y, Right, Bottom : Integer;
                     Color : RGB; Round : Boolean) is
   begin
      if P.Count < Index'Last then
         P.Count := P.Count + 1;
         P.Commands (P.Count) :=
           Word'Mod (X) + Word'Mod (Y) * 2**9 + Word'Mod (Right) * 2**17
           + Word'Mod (Bottom) * 2**26 + Color * 2**36
           + (if Round then 2**60 else 0);
      end if;
   end Append;

   procedure Box (P : in out Picture; X, Y, W, H : Integer; Color : RGB) is
   begin
      Append (P, X, Y, X + W, Y + H, Color, False);
   end Box;

   procedure Clear (P : out Picture; Color : RGB) is
   begin
      P.Count := 0;
      for I in Index loop
         P.Commands (I) := 0;
      end loop;
      Box (P, 0, 0, 384, 240, Color);
   end Clear;

   procedure Disc (P : in out Picture; X, Y, R : Integer; Color : RGB) is
   begin
      Append (P, X - R, Y - R, X + R, Y + R, Color, True);
   end Disc;

   function Valid (V : Word) return Boolean is
      X : constant Word := V mod 512;
      Y : constant Word := V / 2**9 mod 256;
      Right : constant Word := V / 2**17 mod 512;
      Bottom : constant Word := V / 2**26 mod 256;
   begin
      return V = 0 or else
        (V < 2**61 and then V / 2**34 mod 4 = 0 and then X < Right
         and then Right <= 384 and then Y < Bottom and then Bottom <= 240
         and then (V < 2**60 or else
           (Right - X = Bottom - Y and then Right - X <= 40 and then (Right - X) mod 2 = 0)));
   end Valid;

   procedure Publish (P : Picture; Ticket : Word) is
   begin
      for I in Index loop
         Store (Output + Word (I)*8, P.Commands (I));
      end loop;
      Store (Output, Ticket);
   end Publish;
end Canvas;
