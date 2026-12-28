with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Launch;
with Network;
with Tiles;

--  Alternative EL0 boot policy for the headless network guest. CPU 0 owns
--  the serial actor, CPU 1 runs the NIC stack. Each remaining CPU receives
--  one independent, finite, rights-free child per wave of claimed tiles.
procedure Farm (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   Base : constant Word := 64;
   Network_Group : constant Word := 2;
   Start_Wave : constant Word := 1;
   Join_Wave : constant Word := 2;
   Ids : array (Word range 1 .. 32) of Word := (others => 0);
   Active : Word := 0;
   Start, Dispatched : Word := 0;
   Port : Link := (others => 0);
   Msg : Network.Message;
   V : Word;

   procedure Work is
      First, Last, CPU, Result : Word;
      R : Report;
   begin
      CPU := Core;
      First := Stamp;
      Result := Word (Tiles.Render (Natural (Role - Base)));
      Last := Stamp;
      --  Result, CPU and two 100 us timestamps in the return register.
      --  The parent checks the wrap interval against the measured wave.
      Control (2, Result + CPU * 2 ** 27 +
               ((First / (Hz / 10000)) mod 32768) * 2 ** 33 +
               ((Last / (Hz / 10000)) mod 32768) * 2 ** 48, 0, 0, 0, R);
      Fail;
   end Work;

   procedure Dispatch (Count : Word) is
      R : Report;
      Tile : Word;
   begin
      if Active /= 0 or else Count not in 1 .. 32 or else Count + Network_Group > CPUs then Fail; end if;
      for I in Word range 1 .. Count loop
         Receive (Port, Tile);
         if Tile > Word (Tiles.Stripe'Last) then Fail; end if;
         Control (1, Base + Tile, 0, 0, Hz, R);
         Require (R.Status = 0);
         Ids (I) := R.Value;
      end loop;
      Start := Stamp;
      for I in Word range 1 .. Count loop
         Call (7, Ids (I), I + 1, Hz);
      end loop;
      Active := Count;
      Dispatched := Stamp;
      Send (Port, Count);
      Flush (Port);
   end Dispatch;

   --  Between Dispatch and Join the owner can serve the network. No
   --  new wave can reuse a child slot until all receipts are collected.
   procedure Join is
      R : Report;
      Joining, Now : Word;
   begin
      if Active not in 1 .. 32 then Fail; end if;
      Joining := Stamp;
      for I in Word range 1 .. Active loop
         loop
            Control (5, Ids (I), 0, 0, 0, R);
            exit when R.Status /= 7;
            Now := Stamp;
            Call (14, Now + Hz / 10000);
         end loop;
         Require (R.Status = 0 and R.Tag in 1 .. Hz);
         Send (Port, R.Value);
         Send (Port, Hz - R.Tag);
      end loop;
      Now := Stamp;
      Require (Now - Start < 3 * Hz);
      Send (Port, (Start / (Hz / 10000)) mod 32768);
      Send (Port, Now - Start);
      Send (Port, Dispatched - Start);
      Send (Port, Joining - Start);
      Active := 0;
   end Join;

begin
   if Hz not in 10000 .. 100_000_000 or CPUs not in 4 .. 36 then Fail; end if;
   case Role is
      when 0 =>
         Launch (Hz, Network_Group, Grant, Period, Max_Turn, Max_Turn, 36);
      when Driver => Serial;
      when 1 => Schedule (1, Network_Group, Hz);
      when Base .. Base + Word (Tiles.Stripe'Last) => Work;
      when Coordinator =>
         Connect (Network_Group);
         Port.Id := Load (Queues);
         loop
            V := Load (Box (1) + 8);
            exit when V = 1;
            Call (14, 0);
         end loop;
         Send (Port, CPUs);
         Send (Port, Hz);
         Network.Open (Port, Hz, Network_Group, False, False);
         loop
            Network.Read_Command (Port, Msg);
            exit when Msg (0) = 0;
            if Msg (0) = Start_Wave then
               Dispatch (Msg (1));
            elsif Msg (0) = Join_Wave then
               Join;
            else
               Require (Msg (0) = Network.Ticket);
               Network.Execute (Port, Msg);
            end if;
         end loop;
         Require (Active = 0);
         Network.Close (Port);
         Flush (Port);
      when others => Fail;
   end case;
end Farm;
