with Pages; use Pages;
with Space_Loader;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
--  CPU zero schedules the serial actor, handles the desktop protocol,
--  installs programs and publishes external events to the scheduler group.
with Work_Queues;
with Network;
with Platform;
with Desk_Book;
with Disk_Service;
procedure Desktop (Hz, CPUs : Word) with SPARK_Mode is
   Collection : constant Disk_Service.Endpoint := Disk_Service.Collection;
   Collection_Port : constant Word := 16#4341_4445_5456_4F4C#;
   --  Forward one bounded fragment. The actor owns decoding and commit.
   procedure Transfer (Link_Port : in out Link; Length : Word) is
      Value, Octet, N : Word;
   begin
      if Length not in 80 .. 4048 then Fail; end if;
      for I in Word range 1 .. (Length + 7) / 8 loop
         Value := 0;
         for J in 0 .. 7 loop
            Receive (Link_Port, Octet);
            Value := Value or Octet * 2 ** (8 * J);
         end loop;
         Store (Disk_Service.Input (Collection) + I * 8, Value);
      end loop;
      Store (Disk_Service.Input (Collection) + 4088, Length);
      Disk_Service.Run (Collection);
      N := Load (Disk_Service.Output (Collection) + 24);
      if N > 3968 then Fail; end if;
      for I in Word range 1 .. 3 + (N + 7) / 8 loop
         Value := Load (Disk_Service.Output (Collection) + I * 8);
         Send (Link_Port, Value);
      end loop;
   end Transfer;

   subtype Channel is Work_Queues.Local_Slot;
   subtype Client is Channel range 1 .. 3;
   type Receipt is array (0 .. 9) of Word;
   type Job is record
      Id, Ticket, Grant, Left, Core : Word;
      Final : Receipt;
   end record;
   Empty : constant Job := (0, 0, 0, 0, 0, (others => 0));
   Jobs : array (Channel) of Job := (others => Empty);
   Span : constant Word := 2 ** 32;
   Port : Link := (others => 0);
   Reply : constant Word := Shared + 6 * 4096;
   Request : constant Word := Shared + 7 * 4096;
   Exits : Word := 0;
   Accepted : array (Client) of Space_Loader.Choice := (others => Space_Loader.Blank);
   From_Space : constant Word := 2 ** 24;
   Retire : constant Word := 2 ** 21;
   Drawing, Direct : Boolean;
   Upper : constant Word := 65536;

   procedure Put (V : Word) is
   begin
      Send (Port, V);
   end Put;

   procedure Read (Value : out Word) is
      V : Word;
      Scale : Word := 1;
   begin
      Value := 0;
      for I in 1 .. 8 loop
         Receive (Port, V);
         Value := Value + V * Scale;
         Scale := Scale * 256;
      end loop;
   end Read;

   --  Guest console with two directional page pairs. Only the collection
   --  actor has a disk. Its private operation 17 accepts one REPL message.
   Console_Port : constant Word := 16#4341_4445_5452_4550#;
   Line_In : constant Word := Shared + 22 * 4096;
   Line_Out : constant Word := Line_In + 4096;
   Query : constant Word := Line_In + 8192;
   Answer : constant Word := Line_In + 12288;
   Interpreter, Line, Transaction, Credit : Word := 0;
   Stopped : Boolean := False;

   procedure Open_Prompt is
      Entry_PC : Word;
      R : Report;
   begin
      --  Reuse the collection bootstrap stub, selecting only image 3.
      Space_Loader.Storage_Entry (False, Entry_PC);
      Startup := (1, 48, 11, 0, Hz, 11, others => 0);
      Control (8, Entry_PC, 40, 0, 0, R);
      Require (R.Status = 0);
      Interpreter := R.Value;
      for K in Word range 0 .. 2047 loop Store (Line_In + 8 * K, 0); end loop;
      for K in Word range 0 .. 3 loop
         Call (9, Interpreter, 22 + K, 16#400B_0000# + K * 4096,
               (if K in 1 .. 2 then 1 else 0));
      end loop;
      Call (20, Interpreter, 7);
   end Open_Prompt;

   procedure Resolve is
      Target : constant Word := Disk_Service.Input (Collection);
      Source : constant Word := Disk_Service.Output (Collection);
      Valid : Boolean;
      V : Word;
   begin
      Store (Target + 8, 17);
      Store (Target + 4088, 0);
      for K in Word range 1 .. 142 loop
         V := Load (Query + K * 8);
         Store (Target + 8 + K * 8, V);
      end loop;
      Disk_Service.Run (Collection);
      V := Load (Source + 8);
      Valid := V = 0;
      V := Load (Source + 24);
      Valid := Valid and V = 1136;
      for K in Word range 1 .. 142 loop
         if Valid then V := Load (Source + 24 + K * 8);
         else V := (if K = 1 then 7 else 0); end if;
         Store (Answer + K * 8, V);
      end loop;
      Transaction := Transaction + 1;
      Store (Answer, Transaction);
   end Resolve;

   --  At most 100 ms of interpreter CPU per input. Count only charged
   --  ticks. A sleeping evaluator consumes nothing between submissions.
   procedure Evaluate (Size : Word) is
      R : Report;
      V, N, Before : Word;
      Allowance : Word := Hz / 10;
      Snapshot : constant Word := Line_In + 264 * 8;
   begin
      Require (Size <= 2048);
      if Interpreter = 0 then Open_Prompt; end if;
      for K in Word range 1 .. (Size + 7) / 8 loop
         Read (V);
         Store (Line_In + 8 + K * 8, V);
      end loop;
      if Stopped then Put (0); return; end if;
      Store (Snapshot, CPUs);
      Store (Snapshot + 8, Hz);
      V := Load (Reply + 8);
      Store (Snapshot + 16, V);
      for I in Channel loop
         V := Snapshot + 24 + Word (I) * 32;
         Store (V, Jobs (I).Id);
         Store (V + 8, Jobs (I).Ticket);
         Store (V + 16, Jobs (I).Left);
         Store (V + 24, Jobs (I).Core);
      end loop;
      Line := Line + 1;
      Store (Line_In + 8, Size);
      Store (Line_In, Line);
      Call (17, Interpreter);
      while Allowance > 0 loop
         if Credit = 0 then
            Credit := Hz / 10;
            Call (11, Interpreter, Credit);
         end if;
         Before := Credit;
         Control (4, Interpreter, Allowance, 0, 0, R);
         exit when R.Status not in Paused | No_Time | 7;
         Control (12, Interpreter, 0, 0, 0, R);
         exit when R.Status /= 0 or R.Value not in 1 .. 3 or R.Left > Before;
         Credit := R.Left;
         Allowance := Allowance - Word'Min (Allowance, Before - Credit);
         if R.Value /= 1 then
            V := Load (Line_Out);
            if V = Line then
               N := Load (Line_Out + 8);
               exit when N not in 3 .. 4080;
               Put (N);
               for K in Word range 1 .. (N + 7) / 8 loop
                  V := Load (Line_Out + 8 + K * 8);
                  Put (V);
               end loop;
               return;
            end if;
            V := Load (Query);
            if V = Transaction + 1 then
               Resolve;
               Call (17, Interpreter);
            elsif R.Value = 2 then exit;
            end if;
         end if;
      end loop;
      Stopped := True;
      Put (0);
   end Evaluate;

   procedure Life (I : Client; Dead, Input : Word) is
   begin
      Store (Request + 2048 + Word (I - 1) * 8,
             4 * (2 * (Jobs (I).Ticket / Span) + Dead) + Input);
      Call (17, Jobs (0).Id);
   end Life;

   procedure Install (I : Channel; PC, Ticket : Word) is
      R : Report;
      Id, Frame_Number : Word;
      procedure Map (Page, Address, Writable : Word) is
      begin
         Call (9, Id, Page, Address, Writable);
      end Map;
   begin
      Require (PC /= 0 and Jobs (I).Id = 0);
      Startup := (1, 48, Ticket, 0, Hz, Ticket, others => 0);
      --  These ASIDs are part of the existing owner receipt format.
      Control (8, PC, 20 + 2 * Word (I), 0, 0, R);
      Require (R.Status = 0);
      Id := R.Value;
      Jobs (I) := (Id, Ticket, 0, 0, 0, (others => 0));
      if I = 0 then
         for N in Word range 0 .. 5 loop
            Map (N, 16#400B_0000# + (if N < 2 then N else N xor 1) * 4096, N mod 2);
         end loop;
         Map (6, 16#400C_4000#, 1);
         Map (7, 16#400C_5000#, 0);
      else
         Frame_Number := 2 * Word (I - 1);
         --  All previous turns have stopped before page reuse.
         for K in Word range 0 .. 1023 loop
            Store (Shared + Frame_Number * 4096 + 8 * K, 0);
         end loop;
         Map (Frame_Number + 1, 16#400B_0000#, 0);
         Map (Frame_Number, 16#400B_1000#, 1);
         Call (10, Jobs (0).Id, Word (I - 1), Id);
         Call (10, Id, 0, Jobs (0).Id);
      end if;
      Admit (I, Id, CPUs);
   end Install;

   procedure Close (I : Channel) is
      J : Job renames Jobs (I);
      R : Report;
   begin
      if J.Id = 0 then return; end if;
      Control (13, J.Id, 0, 0, 0, R);
      Require (R.Status = 0 and R.Value <= J.Grant);
      Desk_Book.Settle (Word (I), R.Value);
      J.Final := (J.Ticket, 0, 0, 0, J.Grant - R.Value, R.Value, J.Core, R.Tag, 0, 0);
      J.Id := 0;
      J.Left := 0;
      if I /= 0 then Life (I, 1, 0); end if;
   end Close;

   procedure Final (I : Channel) is
   begin
      for V of Jobs (I).Final loop Put (V); end loop;
   end Final;

   --  The schedulers drain signals and continuations independently.
   --  Quiescence protects the snapshots and changes to actors or mappings.
   procedure Settle is
      R : Report;
      Live : Work_Queues.Mask;
      Changed : Boolean;
   begin
      loop
         Live := 0;
         for I in Channel loop
            if Jobs (I).Id /= 0 then Live := Live or Work_Queues.Bit (I); end if;
         end loop;
         pragma Assert ((Live and Work_Queues.Upper) = 0);
         Publish (Live, CPUs);
         Drain;
         Changed := False;
         for I in Channel loop
            if Jobs (I).Id /= 0 then
               Control (12, Jobs (I).Id, 0, 0, 0, R);
               Require (R.Status = 0 and R.Value in 2 .. 4);
               Jobs (I).Left := R.Left;
               if R.Left = 0 then Desk_Book.Settle (Word (I), 0); end if;
               Jobs (I).Core := Load (Home (I));
               if R.Value = 4 then
                  Require (I /= 0);
                  Close (I);
                  Exits := Exits or 2 ** I;
                  Changed := True;
               end if;
            end if;
         end loop;
         --  Retiring a client publishes another input to the compositor.
         exit when not Changed;
      end loop;
   end Settle;

   --  A frame reply normally changes just the simulation. Keep the last
   --  delivered (generation, ticket) for each view on this reliable link.
   --  A changed view always carries its entire list, including cleared words.
   View_Bytes : constant Word := 73 * 8;
   Delivered : array (Client) of Word := (others => 0);
   procedure Send_Views (Base : Word) is
      --  Little-endian mask, four last dispatched CPUs, version, 'D', 'C'.
      Header : Word := 16#4344_0100_0000_0000#;
      Size : Word := 8;
      Address, Ticket, Value : Word;
   begin
      for I in Channel loop
         if Jobs (I).Id /= 0 then
            Header := Header or Jobs (I).Core * 2 ** (8 * (I + 1));
         end if;
      end loop;
      for I in Client loop
         Address := Base + Word (I - 1) * View_Bytes;
         Ticket := Load (Address);
         if Jobs (I).Id /= 0 and Ticket / Span = Jobs (I).Ticket / Span
           and Ticket mod Span /= 0 and Ticket /= Delivered (I)
         then
            Header := Header or 2 ** (I - 1);
            Size := Size + View_Bytes;
            Delivered (I) := Ticket;
         end if;
      end loop;
      Put (Size);
      Put (Header);
      for I in Client loop
         if (Header and 2 ** (I - 1)) /= 0 then
            Address := Base + Word (I - 1) * View_Bytes;
            for K in Word range 0 .. View_Bytes / 8 - 1 loop
               Value := Load (Address + K * 8);
               Put (Value);
            end loop;
         end if;
      end loop;
   end Send_Views;

   procedure Sample (Want : Word; Collect : Boolean) is
      Frames, Received, Length, Base, Value : Word;
      Migrations : Word := 0;
   begin
      Frames := Load (Reply + 8);
      Received := Load (Reply + 16);
      Put (0); Put (Network.Ticket);
      Value := Stamp;
      Put (Value);
      for K in Word range 1 .. CPUs - 1 loop
         Value := Load (Steals (K));
         Migrations := Migrations + Value;
      end loop;
      Put (Migrations);
      for J of Jobs loop Put (J.Left); end loop;
      --  Desktop-specific diagnostics in the reserved hardware words.
      Put (Port.Cutoffs); Put (Port.Renewals); Put (Port.Id); Put (CPUs);
      Put (Frames); Put (Received);
      Put (Port.Turns);
      for K in Word range 1 .. CPUs - 1 loop
         Value := Load (Box (K) + 16);
         Put (Value);
      end loop;
      Put (Exits);
      for I in Client loop
         if (Exits and 2 ** I) /= 0 then Final (I); end if;
      end loop;
      Exits := 0;
      if Collect and Frames > Want then
         Length := Load (Reply + 24);
         Base := Reply + 32;
         if Length = 3 * View_Bytes then
            Send_Views (Base);
            return;
         elsif Length >= Upper then
            Base := Reply + 2048;
            Length := Length - Upper;
         end if;
         Require (Length in 1 .. 2016);
         Put (Length);
         for K in Word range 1 .. (Length + 7) / 8 loop
            Value := Load (Base + (K - 1) * 8);
            Put (Value);
         end loop;
      end if;
   end Sample;

   --  Init delegates its image and grant authority here. The initial
   --  template contains only the storage entries. All other roles come
   --  from the private collection before the first console command.
   procedure Boot_Desktop is
      Boot_Id, Mode, Entry_PC, Attempt, Limit : Word;
      Enabled : Boolean := False;
      Owner : Boolean;
      Selected : array (Channel) of Space_Loader.Choice := (others => Space_Loader.Blank);
      Names : array (Channel) of Desk_Book.Label;
      Reasons : array (Channel) of Word;
   begin
      Read (Boot_Id);
      Read (Mode);
      if Boot_Id = 0 or Mode not in 0 | 20 | 50 | 150 then Fail; end if;
      Space_Loader.Storage_Entry (True, Entry_PC);
      Desk_Book.Open (Port, Hz, Entry_PC);
      Space_Loader.Storage_Entry (False, Entry_PC);
      Disk_Service.Open (Collection, Hz, Entry_PC);
      Store (Disk_Service.Input (Collection) + 8, 0);
      Disk_Service.Run (Collection);
      Put (10);
      Space_Loader.Select_Plan;
      for I in Channel loop
         Jobs (I).Ticket := Word (I + 1);
         Space_Loader.Boot (Word (I), Selected (I), Names (I), Owner, Reasons (I), Entry_PC);
         if I = 0 then
            if Entry_PC = 0 then Put (0); Flush (Port); Fail; end if;
            Enabled := Owner and Mode /= 0;
         end if;
         if Entry_PC /= 0 then
            Install (I, Entry_PC, Word (I + 1));
            if I /= 0 then
               Accepted (I) := Selected (I);
               Life (I, 0, Selected (I) (0));
            end if;
         elsif I /= 0 then
            Life (I, 1, 0);
         end if;
      end loop;
      Put (1);
      Network.Open (Port, Hz, CPUs, True, False);
      --  Authorize each execution only after all essential services exist.
      for I in Channel loop
         Attempt := 0;
         Limit := Desk_Book.Boot_Limit (Word (I), Mode, Enabled, Jobs (I).Id);
         if Limit /= 0 then
            if Jobs (I).Id = 0 then Fail; end if;
            Desk_Book.Start (Word (I), Jobs (I).Id, Boot_Id, Limit, Names (I),
                             Jobs (I).Grant, Attempt);
            Jobs (I).Left := Jobs (I).Grant;
         end if;
         Put (Reasons (I));
         for V of Selected (I) loop Put (V); end loop;
         for V of Names (I) loop Put (V); end loop;
         Put (Jobs (I).Grant);
         Put (Attempt);
      end loop;
      if Enabled then Settle; end if;
   end Boot_Desktop;

   --  Retire all execution and DMA authority before handing control back
   --  to init. No work remains in the queue when this barrier starts.
   procedure Quiesce is
      R : Report;
      Value, Runner : Word;
   begin
      Drain;
      Store (Shutdown, 1);
      for CPU in Word range 1 .. CPUs - 1 loop
         Runner := Load (Box (CPU));
         Call (17, Runner);
         --  Reissue succeeds only after a detached scheduler has exited.
         --  Leave the replacement unstarted until the old root disappears.
         loop
            Control (23, Runner, 0, 0, 0, R);
            exit when R.Status = 0;
         end loop;
      end loop;
      for E in Disk_Service.Endpoint loop
         Store (Disk_Service.Input (E) + 4088, 0);
         Store (Disk_Service.Input (E) + 8, Word'Last);
         Disk_Service.Run (E);
         Value := Load (Disk_Service.Output (E) + 8);
         Require (Value = 0);
      end loop;
      Flush (Port);
      Require (Port.Unsent = 0 and Port.Available = 0);
      Store (Serial_Page, Word'Last);
      loop
         Control (4, Port.Id, Max_Turn, 0, 0, R);
         exit when R.Status = 0;
         Require (R.Status = No_Time and R.Value /= 0);
         Call (14, R.Value);
      end loop;
      Value := Load (Serial_Page);
      Require (Value = 0);
   end Quiesce;

   Msg : Network.Message;
   Ticket : Word := 0;
   Replace_Kernel : Boolean := False;
   Value, PC, Id : Word;
   Which : Channel;
begin
   Require (CPUs in 2 .. 36 and Hz >= 1000);
   for K in Word range 0 .. 4095 loop Store (Shared + K * 8, 0); end loop;
   Port.Id := Load (Queues);
   if Platform.Apple then
      Ticket := Load (Warm_Ticket);
      if Ticket >= 65536 then
         Port.Sequence := Load (Batch);
         Port.Generation := Load (Incarnation);
         Put (Ticket);
      end if;
   end if;
   for CPU in Word range 1 .. CPUs - 1 loop
      loop
         Value := Load (Box (CPU) + 8);
         exit when Value = CPU;
         Call (14, 0);
      end loop;
   end loop;
   Put (16#4341_4445_544E_08#); Put (CPUs); Put (Hz);
   Read (Value);
   Require (Value in Word'Last | Network.Combined | Network.Persistent
            or (Platform.Apple and Value = Network.Application));
   Drawing := Value = Network.Combined;
   Direct := Value = Network.Application;
   if Drawing then
      Boot_Desktop;
   else
      Network.Open (Port, Hz, CPUs, False, Value = Network.Persistent,
                    With_Mailbox => Direct);
      if Direct then Network.Open_Storage (Port); end if;
   end if;
   Put (16#4341_4445_544E_02#);
   Put (16#4341_4445_540F#); Put (Hz); Put (183);
   loop
      Network.Read_Command (Port, Msg);
      if Drawing then
         Desk_Book.Check_Next (Msg (0) in Network.Ticket | Network.Ethernet
                              and Msg (2) in 1 .. 4 and Msg (4) = 0);
      end if;
      exit when Msg (0) = 0;
      if Drawing and Msg (0) = Collection_Port then
         Transfer (Port, Msg (1));
      elsif Drawing and Platform.Apple and Ticket = 0 and Msg (0) = Console_Port then
         Evaluate (Msg (1));
      elsif Drawing and Msg (0) = Desk_Book.Selector then
         Desk_Book.Request (Port);
      elsif Direct and Msg (0) = Network.Application then
         Network.Submit (Port, Msg (1));
      elsif not Drawing or Msg (0) = Network.Ethernet then
         Require (Msg (0) = (if Drawing then Network.Ethernet else Network.Ticket));
         Network.Execute (Port, Msg);
      else
         Require (Msg (0) = Network.Ticket);
         if Msg (4) in Retire | From_Space then
            Id := Msg (3);
            if Id mod Span not in 2 .. 4 then Fail; end if;
            Which := Channel (Id mod Span - 1);
            Require (Id = Jobs (Which).Ticket);
            if Msg (4) = Retire then
               Close (Which);
               Final (Which);
            else
               if Msg (2) > 1 then Fail; end if;
               Space_Loader.Fetch (Port, Word (Which), Msg (2) = 1,
                                   Jobs (Which).Id = 0 and Id / Span < Span - 1,
                                   Accepted (Which), PC);
               Value := Accepted (Which) (0);
               if PC = 0 or Jobs (Which).Id /= 0 or Id / Span = Span - 1 then
                  Put (0);
               else
                  Install (Which, PC, Id + Span);
                  Life (Which, 0, Value);
                  Put (Id + Span);
               end if;
            end if;
         elsif Msg (2) /= 0 then
            if Msg (2) not in 1 .. 4 then Fail; end if;
            Which := Channel (Msg (2) - 1);
            Desk_Book.Issue (Word (Which), Jobs (Which).Id, Msg (3));
            Jobs (Which).Grant := Msg (3);
         elsif Msg (4) not in 0 | Word'Last then
            Require (Msg (4) in 33 | 57);
            for K in Word range 1 .. Msg (4) / 8 loop
               Read (Value);
               Store (Request + 8 + 8 * K, Value);
            end loop;
            Store (Request + 8, Msg (4));
            Store (Request, Msg (1) + 1);
            Call (17, Jobs (0).Id);
         end if;
         if Msg (2) /= 0 or Msg (4) not in 0 | Word'Last then Settle; end if;
         Sample (Msg (1), Msg (4) = Word'Last);
      end if;
   end loop;
   if Drawing then
      for I in reverse Channel loop
         if Jobs (I).Id /= 0 then Close (I); end if;
      end loop;
      for I in Channel loop
         if Jobs (I).Final (0) /= 0 then Final (I); end if;
      end loop;
   end if;
   Network.Close (Port);
   if Platform.Apple and Drawing and Ticket /= 0 and Msg (1) = 16#4B45_454C# then
      Require (Ticket / 65536 < 16383 and Port.Generation < 16383);
      Space_Loader.Replacement (Msg (2), Msg (3), Msg (4));
      Quiesce;
      Replace_Kernel := True;
   end if;
   if Drawing then
      if Interpreter /= 0 then Call (13, Interpreter); end if;
      Disk_Service.Close (Collection);
      Desk_Book.Close;
   end if;
   Flush (Port);
   Require (Port.Unsent = 0);
   --  Only init and its designated constructor hold the startup window.
   --  The scheduler queue cannot authorize a kernel switch.
   if Platform.Apple then
      Store (16#4015_0FF8#, (if Replace_Kernel then 16#4B45_454C# else 0));
   end if;
end Desktop;
