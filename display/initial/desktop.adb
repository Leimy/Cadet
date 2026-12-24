with Pages; use Pages;
with Images;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
--  CPU zero schedules the serial actor, handles the desktop protocol,
--  installs programs and assigns work to the local run queues.
procedure Desktop (Hz, CPUs : Word) with SPARK_Mode is
   subtype Channel is Natural range 0 .. 3;
   subtype Client is Channel range 1 .. 3;
   type Receipt is array (0 .. 9) of Word;
   type Job is record
      Id, Ticket, Grant, Left, Core : Word;
      Final : Receipt;
   end record;
   Empty : constant Job := (0, 0, 0, 0, 0, (others => 0));
   Jobs : array (Channel) of Job := (others => Empty);
   Span : constant Word := 2 ** 32;
   Source : Images.Buffer with Import, External_Name => "elf_file";
   Port : Link := (others => 0);
   Reply : constant Word := Shared + 6 * 4096;
   Request : constant Word := Shared + 7 * 4096;
   Next_CPU : Word := 1;
   Exits : Word := 0;
   Restarts : constant Word := 2 ** 23;
   Retire : constant Word := 2 ** 21;
   Network : constant Word := Word'Last - 8;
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

   --  The wire encodes each run of zeros as zero followed by its length.
   --  Validate a replacement before touching a previous execution's record.
   procedure Receive_Bytes (Size : Word) is
      Pos : Word := 0;
      V, N : Word;
   begin
      if Size not in 1 .. 65536 then Fail; end if;
      while Pos < Size loop
         Receive (Port, V);
         N := 1;
         if V = 0 then Receive (Port, N); end if;
         if N not in 1 .. Size - Pos then Fail; end if;
         for K in Word range 0 .. N - 1 loop
            Source (Natural (Pos + K)) := Images.Byte'Mod (V);
         end loop;
         Pos := Pos + N;
      end loop;
   end Receive_Bytes;

   procedure Receive_Image (Size : Word; PC : out Word) is
   begin
      Receive_Bytes (Size);
      Images.Decode (Source, Size, Staging, PC);
   end Receive_Image;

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
   end Install;

   procedure Close (I : Channel) is
      J : Job renames Jobs (I);
      R : Report;
   begin
      if J.Id = 0 then return; end if;
      Control (13, J.Id, 0, 0, 0, R);
      Require (R.Status = 0 and R.Value <= J.Grant);
      J.Final := (J.Ticket, 0, 0, 0, J.Grant - R.Value, R.Value, J.Core, R.Tag, 0, 0);
      J.Id := 0;
      J.Left := 0;
      if I /= 0 then Life (I, 1, 0); end if;
   end Close;

   procedure Final (I : Channel) is
   begin
      for V of Jobs (I).Final loop Put (V); end loop;
   end Final;

   --  Give each child exactly one runner before publishing a wave.
   --  Keep page and link changes outside that wave.
   procedure Settle is
      R : Report;
      Dest : array (Channel) of Word;
      Changed : Boolean;
      Runner, Pending : Word;
   begin
      if CPUs < 2 then Fail; end if;
      loop
         Dest := (others => 0);
         Changed := False;
         for I in Channel loop
            if Jobs (I).Id /= 0 then
               Control (12, Jobs (I).Id, 0, 0, 0, R);
               Require (R.Status = 0);
               Jobs (I).Left := R.Left;
               if R.Value = 4 then
                  Require (I /= 0);
                  Close (I);
                  Exits := Exits or 2 ** I;
                  Changed := True;
               elsif R.Value = 1 then
                  Runner := Load (Box (Next_CPU));
                  Call (3, Jobs (I).Id, Runner);
                  Dest (I) := Next_CPU;
                  Jobs (I).Core := Next_CPU;
                  Next_CPU := Next_CPU mod (CPUs - 1) + 1;
                  Changed := True;
               end if;
            end if;
         end loop;
         exit when not Changed;
         for I in Channel loop
            if Dest (I) /= 0 then
               Store (Entry_At (Dest (I), Word (I)), Jobs (I).Id);
               Runner := Load (Box (Dest (I)));
               Call (17, Runner);
            end if;
         end loop;
         for I in Channel loop
            if Dest (I) /= 0 then
               loop
                  Pending := Load (Entry_At (Dest (I), Word (I)));
                  exit when Pending = 0;
                  Call (14, 0);
               end loop;
            end if;
         end loop;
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
   begin
      Frames := Load (Reply + 8);
      Received := Load (Reply + 16);
      Put (0); Put (Network);
      Value := Stamp;
      Put (Value); Put (0);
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

   Msg : Words (0 .. 4);
   Size, Value, PC, Id : Word;
   Which : Channel;
begin
   Require (CPUs in 2 .. 36 and Hz >= 1000);
   for K in Word range 0 .. 4095 loop Store (Shared + K * 8, 0); end loop;
   Port.Id := Load (Queues);
   for CPU in Word range 1 .. CPUs - 1 loop
      loop
         Value := Load (Box (CPU) + 8);
         exit when Value = CPU;
         Call (14, 0);
      end loop;
   end loop;
   Put (16#4341_4445_544E_08#); Put (CPUs); Put (Hz);
   Read (Value);
   Require (Value = Word'Last);
   for I in Channel range 0 .. 2 loop
      Read (Size);
      Receive_Image (Size, PC);
      Install (I, PC, Word (I + 1));
      Put (Jobs (I).Ticket);
   end loop;
   Jobs (3).Ticket := 4;
   Life (3, 1, 0);
   Put (16#4341_4445_544E_02#);
   Put (16#4341_4445_540F#); Put (Hz); Put (183);
   loop
      for V of Msg loop Read (V); end loop;
      exit when Msg (0) = 0;
      Require (Msg (0) = Network);
      if Msg (4) in Restarts | Retire then
         Id := Msg (3);
         if Id mod Span not in 2 .. 4 then Fail; end if;
         Which := Channel (Id mod Span - 1);
         Require (Id = Jobs (Which).Ticket);
         if Msg (4) = Retire then
            Close (Which);
            Final (Which);
         else
            Receive_Image (Msg (2) / 4, PC);
            if PC = 0 or Jobs (Which).Id /= 0 or Id / Span = Span - 1 then
               Put (0);
            else
               Install (Which, PC, Id + Span);
               Life (Which, 0, Msg (2) mod 4);
               Put (Id + Span);
            end if;
         end if;
      elsif Msg (2) /= 0 then
         if Msg (2) not in 1 .. 4 then Fail; end if;
         Which := Channel (Msg (2) - 1);
         Call (11, Jobs (Which).Id, Msg (3));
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
      Settle;
      Sample (Msg (1), Msg (4) = Word'Last);
   end loop;
   for I in reverse Channel loop
      if Jobs (I).Id /= 0 then Close (I); end if;
   end loop;
   for I in Channel loop
      if Jobs (I).Final (0) /= 0 then Final (I); end if;
   end loop;
   Flush (Port);
   Require (Port.Unsent = 0);
end Desktop;
