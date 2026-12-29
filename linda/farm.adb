with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Launch;
with Receive_Image;
with Network;
with Tiles;
with Rays;
with Platform;
with Authorize;

--  Alternative EL0 boot policy for the headless network guest. CPU 0 owns
--  the serial actor, CPU 1 runs the NIC stack. Each remaining CPU receives
--  one finite child per claimed tile. Image workers share output pages.
procedure Farm (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   Base : constant Word := 64;
   Paint_Base : constant Word := 512;
   Paint_Page : constant Word := 16#400B_0000#;
   Paired : Boolean := False;
   Image, Replaying : Boolean := False;
   --  Keep each panel in a separate page of the existing endowment.
   --  Only the owner writes, before Phase 1. Tile actors get one RO map.
   Scene_Base : constant Word := Shared + 20 * 4096;
   Scene_Page : constant Word := Paint_Page + 4096;
   Panels : Word := 0;
   View : Tiles.Viewport := (0, 0, Tiles.Grid);
   subtype Lane_Id is Word range 1 .. 32;
   Collected, Released : array (Lane_Id) of Boolean := (others => False);
   Started : array (Lane_Id) of Word := (others => 0);
   Latest, Earliest : Word := 0;
   --  One observation per image tile. Keep this in the owner's private
   --  memory and drain only after timing ends. Timestamps are guest-local.
   Trace : array (Word range 1 .. 240) of Word := (others => 0);
   Network_Group : constant Word := 2;
   Start_Wave : constant Word := 1;
   Join_Wave : constant Word := 2;
   Ids : array (Word range 1 .. 32) of Word := (others => 0);
   Active : Word := 0;
   Start, Dispatched : Word := 0;
   Port : Link := (others => 0);
   Msg : Network.Message;
   V, Sample : Word;

   --  Private policy endpoint. Only the owner maps both pages writable.
   Input : constant Word := Shared + 18 * 4096;
   Output : constant Word := Shared + 19 * 4096;
   Policy, Journal, Sequence, Left, Width, Phase : Word := 0;
   Began, Waves, Completed, Peak, Charge, Requests, Waiting, Overlap : Word := 0;
   First_Start, First_End : Word := 0;

   --  Four copies of this trusted renderer share one output page. A
   --  worker may store only in the 1 KiB slice selected by its role.
   function Pixel_Address (Slot : Word; K : Natural) return Word is
     (Paint_Page + Slot * 1024 + 8 * Word (K))
     with Pre => Slot <= 3 and K in Tiles.Rectangle'Range,
          Post => Pixel_Address'Result in
            Paint_Page + Slot * 1024 .. Paint_Page + Slot * 1024 + 1016;

   procedure Work with
     Pre => Hz >= 10000 and then
       Role in Base .. Base + Word (Tiles.Stripe'Last) | Paint_Base .. Paint_Base + 959
   is
      First, Last, CPU, Result, Lane, Address, X, Y, Span, Light, Camera : Word;
      Count, V : Word;
      Codes : Rays.Object_List := (others => 0);
      Pixels : Tiles.Rectangle;
      R : Report;
   begin
      CPU := Core;
      First := Stamp;
      if Role >= Paint_Base then
         Lane := (Role - Paint_Base) / 240;
         Address := Paint_Page + Lane * 1024;
         X := Load (Address);
         Y := Load (Address + 8);
         Span := Load (Address + 16);
         if X > Tiles.Grid or Y > Tiles.Grid or Span > Tiles.Grid then Fail; end if;
         View := (Natural (X), Natural (Y), Natural (Span));
         if not Tiles.Valid (View) then Fail; end if;
         Light := Load (Scene_Page);
         Camera := Load (Scene_Page + 8);
         if Camera = 0 then
            Tiles.Paint (Natural ((Role - Paint_Base) mod 240), View, Pixels);
         elsif Camera in 7 .. 12 and Light <= 12 then
            Count := Load (Scene_Page + 16);
            if Count > Rays.Max_Objects then Fail; end if;
            for J in Codes'Range loop
               exit when Word (J) > Count;
               V := Load (Scene_Page + 16 + 8 * Word (J));
               if V > Word (Rays.Code'Last) then Fail; end if;
               Codes (J) := Rays.Code (V);
            end loop;
            Rays.Paint (Natural ((Role - Paint_Base) mod 240),
                        Natural (Light), Natural (Camera), Codes, Natural (Count), Pixels);
         else
            Fail;
         end if;
         for K in Pixels'Range loop
            Store (Pixel_Address (Lane, K), Word (Pixels (K)));
         end loop;
         Result := (Role - Paint_Base) mod 240;
      else
         Result := Word (Tiles.Render (Natural (Role - Base)));
      end if;
      Last := Stamp;
      --  Result, CPU and two 100 us timestamps in the return register.
      --  The parent checks the wrap interval against the dispatch timestamp.
      Control (2, Result + CPU * 2 ** 27 +
               ((First / (Hz / 10000)) mod 32768) * 2 ** 33 +
               ((Last / (Hz / 10000)) mod 32768) * 2 ** 48, 0, 0, 0, R);
      Fail;
   end Work;

   procedure Dispatch (Count : Word)
     with Pre => not Replaying
   is
      R : Report;
      Tile, Lane, T : Word;
   begin
      if Count not in 1 .. 32 or Count + Network_Group > CPUs
        or (not Image and Active /= 0) then Fail; end if;
      for I in Word range 1 .. Count loop
         if Policy = 0 then
            Receive (Port, Tile);
         else
            Tile := Load (Output + 16 + 8 * I);
         end if;
         Lane := I;
         if Image then
            Lane := Tile / 256;
            Tile := Tile mod 256;
            if Lane not in Lane_Id or else Lane > Width or else Lane + 1 >= CPUs
              or else Ids (Lane) /= 0 or else Released (Lane) then Fail; end if;
         end if;
         if Tile > Word (Tiles.Stripe'Last) then Fail; end if;
         Control (1, (if Image then Paint_Base + ((Lane - 1) mod 4) * 240 + Tile
                      else Base + Tile), 0, 0, Hz, R);
         Require (R.Status = 0);
         Ids (Lane) := R.Value;
         if Image then
            Call (9, R.Value, (Lane - 1) / 4, Paint_Page, 1);
            Store (Shared + (Lane - 1) * 1024, Word (View.Left));
            Store (Shared + (Lane - 1) * 1024 + 8, Word (View.Top));
            Store (Shared + (Lane - 1) * 1024 + 16, Word (View.Span));
            Call (9, R.Value, 20 + (Tile mod 20) / 10, Scene_Page, 0);
            T := Stamp;
            Started (Lane) := T;
            Call (7, R.Value, Lane + 1, Hz);
         end if;
      end loop;
      if Image then
         Active := Active + Count;
         Waves := Waves + 1;
         return;
      end if;
      Start := Stamp;
      for I in Word range 1 .. Count loop
         Call (7, Ids (I), I + 1, Hz);
      end loop;
      Collected := (others => False);
      Latest := 0;
      Earliest := 32768;
      Active := Count;
      Dispatched := Stamp;
      if Policy = 0 then
         Send (Port, Count);
         Flush (Port);
      end if;
   end Dispatch;

   --  Collect independent image lanes. Ownership goes from child to
   --  coordinator at Collect, then to a private snapshot at operation 8.
   --  The original checksum and serial fixtures still use whole waves.
   procedure Join (Poll : Boolean := False; Limit : Word := 32) with Pre => Hz >= 10000 is
      R : Report;
      Joining, Now, Base_Time, End_Time, Low, High, Offset, Origin : Word;
      Finished : Boolean;
      Count : Word := 0;
      Unit : constant Word := Hz / 10000;
   begin
      if Active not in 1 .. 32 or Limit not in 1 .. 32 then Fail; end if;
      Joining := Stamp;
      Base_Time := (Start / Unit) mod 32768;
      loop
         Finished := True;
         for I in Lane_Id loop
            exit when (if Image then Count = Limit else I > Active);
            if (if Image then Ids (I) /= 0 else not Collected (I)) then
               Control (5, Ids (I), 0, 0, 0, R);
               if R.Status = 7 then
                  Finished := False;
                  exit when Policy = 0;
               else
                  Require (R.Status = 0 and R.Tag in 1 .. Hz);
                  Collected (I) := True;
                  if Policy = 0 then
                     Send (Port, R.Value);
                     Send (Port, Hz - R.Tag);
                  else
                     Require ((R.Value / 2 ** 27) mod 64 = I + 1);
                     Origin := (if Image then Started (I) else Start);
                     Base_Time := (Origin / Unit) mod 32768;
                     Low := (R.Value / 2 ** 33 - Base_Time) mod 32768;
                     High := (R.Value / 2 ** 48 - Base_Time) mod 32768;
                     Require (Low < High or (Image and Low = High));
                     if Image then
                        Now := Stamp;
                        Offset := Origin / Unit - Began / Unit;
                        if Now - Origin >= 3 * Hz or Offset >= 2 ** 25 - 32768
                          or Completed >= 240 or R.Value mod 2 ** 27 >= 240 then Fail; end if;
                        Completed := Completed + 1;
                        Trace (Completed) := R.Value mod 2 ** 27 + I * 2 ** 8
                          + (Offset + Low) * 2 ** 14 + (Offset + High) * 2 ** 39;
                        Ids (I) := 0;
                        Released (I) := True;
                        Count := Count + 1;
                        Store (Input + 16 + Count * 8, Trace (Completed));
                     else
                        Store (Input + 16 + 8 * I, R.Value mod 2 ** 27);
                        Latest := Word'Max (Latest, Low);
                        Earliest := Word'Min (Earliest, High);
                     end if;
                     Charge := Charge + Hz - R.Tag;
                  end if;
               end if;
            end if;
         end loop;
         Now := Stamp;
         if Image then
            if Poll or Count > 0 then
               Require (Count <= Active);
               Active := Active - Count;
               Store (Input + 16, Count);
               return;
            end if;
         else
            Require (Now - Start < 3 * Hz);
            exit when Finished;
         end if;
         Call (14, Now + Hz / 10000);
      end loop;
      if Policy = 0 then
         Send (Port, Base_Time);
         Send (Port, Now - Start);
         Send (Port, Dispatched - Start);
         Send (Port, Joining - Start);
      else
         End_Time := (Word'Max (1, Earliest) - 1) * Unit;
         if Earliest > Latest + 1 then Peak := Word'Max (Peak, Active); end if;
         if Waves = 0 then
            First_Start := Start - Began + (Latest + 1) * Unit;
            First_End := Start - Began + End_Time;
         end if;
         Low := Word'Max (Dispatched - Start, (Latest + 1) * Unit);
         High := Word'Min (Joining - Start, End_Time);
         if High > Low then Overlap := Overlap + High - Low; end if;
         Waves := Waves + 1;
         Completed := Completed + Active;
         Store (Input + 16, Active);
      end if;
      Active := 0;
   end Join;

   procedure Install is
      PC : Word := 0;
      N, Packed : Word;
      R : Report;
      Allowed : Boolean;
   begin
      Width := Msg (1);
      if Policy /= 0 or Active /= 0 or Width not in 1 .. 32 or Width + 2 > CPUs
        or Msg (2) not in 1 | 8 | 40 then Fail; end if;
      if Platform.Apple and Paired then
         if Msg (2) /= 40 or Msg (4) not in 0 | 3 .. 5 or
           Width /= (if Msg (4) = 5 then 8 else 32) then Fail; end if;
      else
         Receive_Image (Port, Msg (3), PC);
      end if;
      Store (Input, 0);
      Store (Output, 0);
      for I in Word range 0 .. (if Msg (4) >= 4 then 7 else 3) loop
         Packed := 0;
         for J in 0 .. 7 loop
            Receive (Port, N);
            Packed := Packed or N * 2 ** (J * 8);
         end loop;
         Store (Input + (if I < 4 then 24 else 32) + I * 8, Packed);
      end loop;
      if Platform.Apple and Paired then
         if Msg (4) not in 0 | 3 .. 5 then Fail; end if;
         Authorize (Port, Msg (4), Allowed);
         Send (Port, (if Allowed then 1 else 0));
         Flush (Port);
         if not Allowed then Fail; end if;
         Receive_Image (Port, Msg (3), PC);
      end if;
      Require (PC /= 0);
      --  Only the remote test actor can be asked to split a publication.
      Image := Msg (4) in 3 .. 5;
      Replaying := Msg (4) = 5;
      Require (Image or Msg (4) = 0 or (Width = 32 and Msg (4) in 1 .. 2));
      Store (Input + 56, Msg (4));
      if Replaying then
         Require (Msg (2) in 8 | 40);
         Store (Input + 96, Msg (2));
      end if;
      Startup := (1, 48, Width, 0, Hz, Msg (2), others => 0);
      Control (8, PC, 36, 0, 0, R);
      Require (R.Status = 0);
      Policy := R.Value;
      Call (9, Policy, 18, 16#400B_3000#, 0);
      Call (9, Policy, 19, 16#400B_2000#, 1);
      if not Replaying then Call (20, Policy, 1); end if; -- VM arena
      Left := Hz;
      Call (11, Policy, Left);
      if Msg (4) >= 4 then
         --  Second private image and disk. Only this server gets the
         --  device. It reads policy requests and replies while policy sleeps.
         Receive (Port, N);
         Receive (Port, Packed);
         Receive_Image (Port, N + Packed * 256, PC);
         Require (PC /= 0);
         Control (8, PC, 38, 0, 0, R);
         Require (R.Status = 0);
         Journal := R.Value;
         Call (9, Journal, 19, 16#400B_3000#, 0);
         Call (9, Journal, 18, 16#400B_2000#, 1);
         Call (20, Journal, 3);
         Call (20, Journal, 4);
         Call (11, Journal, Hz);
      end if;
   end Install;

   procedure Drive (Expected : Word) with Pre => Hz >= 10000 is
      R : Report;
      Op, N, Tick, Prior, Window : Word;
      pragma No_Inline (Drive);
      Data : Network.Packet := (others => 0);
      --  After the timer stops, report paint exchanges against the
      --  uncollected workers in the same 100 us bins.
      Spans : array (Word range 1 .. 240) of Word := (others => 0);
      Stored : Word range 0 .. 240 := 0;
      Unit : constant Word := Hz / 10000;
   begin
      if Policy = 0 or Expected /= Phase + 3 then Fail; end if;
      if Platform.Apple and then Paired and then Expected = 3 then
         --  Reserve a local round trip for the two transports to establish
         --  fresh keys. No policy or journal bytes leave before confirmation.
         Data (1) := 16#2031_5343#;
         N := 38;
         Network.Exchange (Data, N);
         if N /= 38 or Data (1) /= 16#2031_5343# then Fail; end if;
      end if;
      Began := Stamp;
      Prior := Left;
      Waves := 0; Completed := 0; Peak := 0; Charge := 0;
      Requests := 0; Waiting := 0; Overlap := 0;
      loop
         if Sequence /= 0 then
            Store (Input, Sequence);
            Call (17, Policy);
         end if;
         loop
            Control (4, Policy, Hz / 500, 0, 0, R);
            if R.Status /= Paused then
               if Replaying then R.Value := Load (Output + 244 * 8); end if;
               Send (Port, Word'Last); Send (Port, R.Value); Flush (Port); Fail;
            end if;
            Control (12, Policy, 0, 0, 0, R);
            Require (R.Status = 0 and R.Value in 1 .. 2 and R.Left in 1 .. Left);
            Left := R.Left;
            exit when R.Value = 2;
         end loop;
         Sequence := Sequence + 1;
         N := Load (Output);
         Require (N = Sequence);
         Op := Load (Output + 8);
         N := Load (Output + 16);
         if Replaying and Op not in 1 | 2 | 5 | 12 then Fail; end if;
         case Op is
            when 12 =>
               --  Replay can open the projection and fetch committed rows.
               --  Never append or seal new rows during this boot.
               Require (Journal /= 0 and Phase <= 1 and N in 1 .. 4
                        and (not Replaying or N in 1 | 4));
               Call (17, Journal);
               loop
                  Control (4, Journal, Hz / 500, 0, 0, R);
                  Require (R.Status = Paused);
                  Control (12, Journal, 0, 0, 0, R);
                  Require (R.Status = 0 and R.Value in 1 .. 2);
                  exit when R.Value = 2;
               end loop;
               N := Load (Input + 8);
               Require (N = Sequence);
            when 2 | 11 =>
               if Phase > 1 or N not in 38 .. 1472 then Fail; end if;
               Tick := Stamp;
               for I in 1 .. Natural ((N + 7) / 8) loop
                  Data (I) := Load (Output + 16 + 8 * Word (I));
               end loop;
               Network.Exchange (Data, N);
               for I in 1 .. Natural ((N + 7) / 8) loop
                  Store (Input + 16 + 8 * Word (I), Data (I));
               end loop;
               Store (Input + 16, N);
               Window := Stamp;
               Waiting := Waiting + Window - Tick;
               Requests := Requests + 1;
               if Op = 11 then
                  if not Image or Phase /= 1 or Active = 0 or Stored >= 240
                    or Completed >= 240 or Window / Unit - Began / Unit >= 2 ** 25
                  then Fail; end if;
                  Stored := Stored + 1;
                  Spans (Stored) := Tick / Unit - Began / Unit
                    + (Window / Unit - Began / Unit) * 2 ** 25 + Completed * 2 ** 50;
               end if;
            when 3 =>
               if Replaying or Phase not in 1 .. 2 or N > Width then Fail; end if;
               Dispatch (N);
            when 4 => Join (N mod 2 = 1, (if Image then N / 2 else 32));
            when 8 =>
               if not Image or else Phase /= 1 or else N not in 1 .. 32
                 or else not Released (N) then Fail; end if;
               Released (N) := False;
               for I in Word range 0 .. 127 loop
                  Tick := Load (Shared + (N - 1) * 1024 + I * 8);
                  Store (Input + 24 + I * 8, Tick);
               end loop;
            when 10 =>
               if not Image or Phase /= 0 or Panels >= 2
                 or N not in 2 .. 2 + Rays.Max_Objects then Fail; end if;
               declare
                  A : constant Word := Scene_Base + 4096 * Panels;
                  Light : constant Word := Load (Output + 24);
                  Camera : constant Word := Load (Output + 32);
                  Code : Word;
               begin
                  if Light > 12 or Camera not in 7 .. 12 then Fail; end if;
                  Store (A, Light);
                  Store (A + 8, Camera);
                  Store (A + 16, N - 2);
                  for J in Word range 1 .. N - 2 loop
                     Code := Load (Output + 32 + J * 8);
                     if Code > Word (Rays.Code'Last) then Fail; end if;
                     Store (A + 16 + J * 8, Code);
                  end loop;
                  Panels := Panels + 1;
               end;
            when 9 =>
               if not Image or Phase /= 0 or N /= 3 then Fail; end if;
               declare
                  X : constant Word := Load (Output + 24);
                  Y : constant Word := Load (Output + 32);
                  Span : constant Word := Load (Output + 40);
               begin
                  if X > Tiles.Grid or Y > Tiles.Grid or Span > Tiles.Grid then Fail; end if;
                  View := (Natural (X), Natural (Y), Natural (Span));
                  if not Tiles.Valid (View) then Fail; end if;
               end;
            when 7 =>
               --  Sleep until the requested deadline, even on early IRQs.
               if Phase /= 1 or Active /= 0 or N not in 1 .. 1000 then Fail; end if;
               Tick := Stamp;
               Window := Tick + (Hz * N + 999) / 1000;
               while Tick < Window loop
                  Call (14, Window);
                  Tick := Stamp;
               end loop;
            when 1 | 5 | 6 =>
               if Panels = 1 then Fail; end if;
               Require (Active = 0 and (if Phase = 0 then Op = 1 else Op = Phase + 4));
               exit;
            when others => Fail;
         end case;
      end loop;
      Tick := Stamp;
      Phase := Phase + 1;
      Send (Port, Op);
      Send (Port, Tick - Began);
      Send (Port, Requests);
      Send (Port, Waiting);
      Send (Port, Prior - Left);
      Send (Port, Completed);
      Send (Port, Waves);
      Send (Port, Peak);
      Send (Port, Charge);
      Send (Port, Overlap);
      Send (Port, First_Start);
      Send (Port, First_End);
      if Op = 5 then
         --  Reclaimed keys are observations, never instructions from UART.
         if N > 240 then Fail; end if;
         Send (Port, N);
         for I in Word range 1 .. N loop
            Tick := Load (Output + 16 + I * 8);
            Send (Port, Tick);
         end loop;
         if Image then
            if Completed > 240 then Fail; end if;
            Tick := Load (Output + 243 * 8);
            Send (Port, Tick);
            for I in Word range 1 .. Completed loop Send (Port, Trace (I)); end loop;
            Send (Port, Stored);
            for I in Word range 1 .. Stored loop Send (Port, Spans (I)); end loop;
         end if;
      end if;
      Flush (Port);
   end Drive;

begin
   if Hz not in 10000 .. 100_000_000 or CPUs not in 4 .. 36 then Fail; end if;
   case Role is
      when 0 =>
         Launch (Hz, Network_Group, Grant, Period, Max_Turn, Max_Turn, 38);
      when Driver => Serial;
      when 1 => Schedule (1, Network_Group, Hz);
      when Base .. Base + Word (Tiles.Stripe'Last) | Paint_Base .. Paint_Base + 959 => Work;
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
         --  Camera zero selects Mandelbrot when the policy sends no panels.
         for I in Word range 0 .. 1 loop
            Store (Scene_Base + I * 4096, 0);
            Store (Scene_Base + I * 4096 + 8, 0);
         end loop;
         --  Signed Station image flag in the EL0 bootstrap page.
         if Platform.Apple then
            V := Load (16#4010_3000#);
            Paired := V = 1;
         end if;
         if Paired then Send (Port, 1); end if;
         Network.Open (Port, Hz, Network_Group, False, False);
         loop
            Network.Read_Command (Port, Msg);
            exit when Msg (0) = 0;
            if Msg (0) = Start_Wave then
               if Paired or Replaying or Policy /= 0 then Fail; end if;
               Dispatch (Msg (1));
            elsif Msg (0) = Join_Wave then
               Require (not Paired and Policy = 0);
               Join;
            elsif Msg (0) in 3 .. 5 then
               if Msg (0) = 3 then Install; end if;
               Drive (Msg (0));
            elsif Platform.Apple and then Paired and then Msg (0) = 7 then
               --  UDP's public identity occupies the tail of channel page
               --  11. No address or length comes from the console.
               Require (Policy = 0);
               V := Load (Shared + 12 * 4096 - 40);
               Send (Port, V);
               if V = 1 then
                  for I in Word range 0 .. 3 loop
                     Sample := Load (Shared + 12 * 4096 - 32 + 8 * I);
                     Send (Port, Sample);
                  end loop;
               end if;
               Flush (Port);
            elsif Msg (0) = 6 then
               Require (Phase = 3);
               V := Load (Output + 16);
               if V not in 1 .. 240 then Fail; end if;
               Send (Port, V);
               for I in Word range 1 .. V loop
                  Sample := Load (Output + 16 + I * 8);
                  Send (Port, Sample);
               end loop;
               Flush (Port);
            else
               Require ((Policy = 0 or Phase in 2 .. 3) and Msg (0) = Network.Ticket);
               if Paired and (Msg (2) not in 1 .. 4 or Msg (4) /= 0) then Fail; end if;
               Network.Execute (Port, Msg);
            end if;
         end loop;
         Require (Active = 0);
         if Journal /= 0 then Call (13, Journal); end if;
         if Policy /= 0 then Call (13, Policy); end if;
         Network.Close (Port);
         Flush (Port);
      when others => Fail;
   end case;
end Farm;
