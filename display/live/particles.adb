with Canvas; use Canvas;
procedure Particles with SPARK_Mode, No_Return, Global => (In_Out => Memory) is
   -- Discrete ballistic motion. Reverse the velocity at a wall and
   -- relaunch from the floor. All state stays in this actor's stack.
   subtype Particle is Integer range 0 .. 13;
   type Body_State is record
      X : Integer range 16 .. 368;
      Y : Integer range 16 .. 207;
      DX : Integer range -7 .. 7;
      DY : Integer range -19 .. 20;
   end record;
   type System_State is array (Particle) of Body_State;
   type Colors is array (0 .. 3) of RGB;
   Palette : constant Colors := (16#67E6CB#, 16#FC9576#, 16#FFC967#, 16#ACA5FF#);
   Balls : System_State;
   P : Picture;
   Last, Generation : Word;
   Ticket : Word;

   procedure Advance (B : in out Body_State; Id : Particle) is
   begin
      if B.X+B.DX not in 16 .. 368 then
         B.DX := -B.DX;
      end if;
      B.X := B.X+B.DX;
      if B.Y+B.DY > 207 then
         B.Y := 207;
         B.DY := -19 + Id mod 9;
      elsif B.Y+B.DY < 16 then
         B.Y := 16;
         B.DY := 0;
      else
         B.Y := B.Y + B.DY;
         B.DY := Integer'Min (20, B.DY + 1);
      end if;
   end Advance;
begin
   for I in Particle loop
      Balls (I) := (22 + 25*I, 30 + (67*I mod 150),
                    (if I mod 2 = 0 then 3 + I mod 5 else -2 - I mod 6), I mod 11 - 5);
   end loop;
   Generation := Load (Startup_Ticket);
   Generation := Generation / Span;
   Last := Generation * Span;
   loop
      Ticket := Load (Input);
      if Ticket / Span /= Generation or else Ticket <= Last then
         Sleep;
      else
         Clear (P, 16#142442#);
         for I in 1 .. 11 loop
            Box (P, 32*I, 0, 1, 221, 16#203353#);
         end loop;
         for I in 1 .. 6 loop
            Box (P, 0, 32*I, 384, 1, 16#203353#);
         end loop;
         Box (P, 0, 221, 384, 19, 16#25395B#);
         Box (P, 0, 221, 384, 2, 16#6E92B0#);
         for I in Particle loop
            declare
               B : Body_State renames Balls (I);
               R : constant Integer := 7 + I mod 8;
            begin
               Advance (B, I);
               Box (P, B.X-R, 227, 2*R, 3, 16#10223B#);
               Disc (P, B.X, B.Y, R, Palette (I mod 4));
               Disc (P, B.X-R/3, B.Y-R/3, R/4, 16#FFF8E4#);
            end;
         end loop;
         Publish (P, Ticket);
         Last := Ticket;
      end if;
   end loop;
end Particles;
