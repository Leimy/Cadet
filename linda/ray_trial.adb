with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Rays;
with Tiles;

--  Standalone EL0 comparison fixture. Both algorithms run in the same
--  actor on the same vCPU. No Station, NIC or console work is timed.
procedure Ray_Trial (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   Width : constant Word := CPUs - 2;
   Input : constant Word := 16#400B_0000#;
   Output : constant Word := 16#400B_2000#;
   Done : constant Word := Output + 4096;

   procedure Setup is
      R : Report;
      Owner, Id : Word;
   begin
      for K in Word range 0 .. 1023 loop Store (Serial_Page + 8 * K, 0); end loop;
      Control (1, Coordinator, 1, 0, 1, R);
      Require (R.Status = 0);
      Owner := R.Value;
      Call (18, Owner, Max_Turn, Max_Turn, 1);
      Control (1, Driver, 2, 0, 1, R);
      Require (R.Status = 0);
      Call (9, R.Value, 16, Serial_Page, 1);
      Call (18, R.Value, Grant, Period, Owner);
      Store (Queues, R.Value);
      for I in Word range 1 .. Width loop
         Control (1, I, 0, 0, 1, R);
         Require (R.Status = 0);
         Id := R.Value;
         Call (9, Id, 20, Input, 0);
         Call (9, Id, 21, Input + 4096, 0);
         Call (9, Id, (I - 1) / 4, Output, 1);
         Call (9, Id, 15, Done, 1);
         Store (Shared + 15 * 4096 + 8 * I, 0);
         Call (18, Id, Max_Turn, Max_Turn, Owner);
         Store (Box (I), Id);
      end loop;
      loop
         Control (4, Owner, Max_Turn, 0, 0, R);
         Require (R.Status = Paused);
      end loop;
   end Setup;

   procedure Run is
      R : Report;
      Port : Link := (others => 0);
      Start, Finish, V, Id, Oct : Word;
      Ready : Boolean;
   begin
      Port.Id := Load (Queues);
      Send (Port, Hz);
      for Side in Word range 0 .. 1 loop
         for J in Word range 0 .. 258 loop
            V := 0;
            for Byte in 0 .. 7 loop
               Receive (Port, Oct);
               if Oct > 255 then Fail; end if;
               V := V or Oct * 2 ** (8 * Byte);
            end loop;
            Store (Shared + (20 + Side) * 4096 + J * 8, V);
         end loop;
      end loop;
      Send (Port, Width);
      for Wave in Word range 0 .. 5 loop
         for Pass in Word range 0 .. 1 loop
            Receive (Port, V);
            Require (V = Wave * 2 + Pass);
            Start := Stamp;
            for I in Word range 1 .. Width loop
               Id := Load (Box (I));
               loop
                  Control (7, Id, I + 1, Max_Turn, 0, R);
                  exit when R.Status = 0;
                  --  A previous publication may just precede its yield.
                  V := Stamp;
                  Require (R.Status = 7 and V - Start < Hz);
               end loop;
            end loop;
            loop
               Ready := True;
               for I in Word range 1 .. Width loop
                  V := Load (Shared + 15 * 4096 + 8 * I);
                  if V /= 1 + Wave * 2 + Pass then Ready := False; end if;
               end loop;
               exit when Ready;
               V := Stamp;
               if V - Start > 30 * Hz then Fail; end if;
               Call (14, V + Hz / 10000);
            end loop;
            Finish := Stamp;
            Send (Port, Finish - Start);
            --  Export one complete wave after timing. The host compares
            --  the two raw results and the distributed image independently.
            for J in Word range 0 .. Width * 128 - 1 loop
               V := Load (Shared + 8 * J);
               Send (Port, V);
            end loop;
            Flush (Port);
         end loop;
      end loop;
      Receive (Port, V);
      Fail;
   end Run;

   procedure Worker is
      Codes : Rays.Object_List;
      Pixels : Tiles.Rectangle;
      Light, Camera, Count, Value, Tile, Address : Word;
   begin
      for Wave in Word range 0 .. 5 loop
         Tile := (97 * (Wave * 40 + Role - 1 + (if Width = 32 then 8 else 0))) mod 240;
         if Tile > Word (Tiles.Stripe'Last) then Fail; end if;
         Address := Input + (Tile mod 20) / 10 * 4096;
         Light := Load (Address);
         Camera := Load (Address + 8);
         Count := Load (Address + 16);
         if Light > 12 or Camera not in 7 .. 12 or Count > Rays.Max_Objects then Fail; end if;
         for J in Codes'Range loop
            Value := Load (Address + 16 + 8 * Word (J));
            if Value > Word (Rays.Code'Last) then Fail; end if;
            Codes (J) := Rays.Code (Value);
         end loop;
         for Pass in Word range 0 .. 1 loop
            Rays.Paint (Natural (Tile), Natural (Light), Natural (Camera), Codes,
                        Natural (Count), Pixels, Linear => Wave mod 2 = Pass);
            for K in Pixels'Range loop
               Store (Output + (Role - 1) mod 4 * 1024 + 8 * Word (K), Word (Pixels (K)));
            end loop;
            Store (Done + 8 * Role, 1 + Wave * 2 + Pass);
            Pause_Turn;
         end loop;
      end loop;
   end Worker;
begin
   if CPUs not in 10 | 34 or Hz not in 10000 .. 100_000_000 then Fail; end if;
   case Role is
      when 0 => Setup;
      when Driver => Serial;
      when Coordinator => Run;
      when 1 .. 32 => Worker;
      when others => Fail;
   end case;
end Ray_Trial;
