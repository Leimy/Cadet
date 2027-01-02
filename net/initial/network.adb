with Platform;
with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Receive_Image;
with Space_Loader;
with Desk_Book;
with Keeper_Policy;
with Work_Queues; use Work_Queues;

--  User-mode owner. A turn, a notification and a credit grant are
--  independent. A peripheral interrupt is never permission to spend.
package body Network with SPARK_Mode is
   subtype Channel is Local_Slot;
   Hz, CPUs, Offset : Word := 0;
   Base : constant Word := Shared + 8 * 4096;
   --  Only the coordinator owns this state. The serial buffers are
   --  passed back to the desktop intact, including any lookahead.
   Port : Link := (others => 0);
   type Actor is record
      Id, Grant, Left : Word;
   end record;
   Actors : array (Channel) of Actor := (others => (0, 0, 0));
   Status_Page : constant Word := Base + 6 * 4096;
   Request : constant Word := Base + 7 * 4096;
   Port_Mask : constant Word := 3 * 65536;
   Mailbox : constant Word := 4 * 65536;
   --  The headless profile leaves the drawing pages unallocated.
   Outbox : constant Word := Shared;
   Inbox : constant Word := Shared + 4096;
   Volume : Boolean := False;
   --  Optional headless service and block driver, and REPL use three lower
   --  queue slots. The application gets only the service's output page.
   Line_In : constant Word := Shared + 6 * 4096;
   Line_Out : constant Word := Shared + 7 * 4096;
   Storage : array (0 .. 2) of Word := (others => 0);
   Sent : Word := 0;
   Enabled : Boolean := False;
   Seen : Word := 0;
   Empty : Boolean := True;

   procedure Put (V : Word) is
   begin
      Send (Port, V);
   end Put;

   procedure Read (Value : out Word; Online : Boolean := False; Count : Word := 8);
   procedure Install (I : Channel; PC : Word; Seeded : Boolean) is
      Id, N : Word;
      R : Report;
   begin
      Require (PC /= 0);
      Startup := (1, 48, Offset + Word (I + 1), 0, Hz, Offset + Word (I + 1), others => 0);
      --  Private bootstrap. The local unlock provider supplies four
      --  words on demand. Peer pin and enrollment mode follow on stdin.
      if Platform.Apple and then Seeded then
         Put (16#4341_4445_5449_4431#);
         Flush (Port);
         for J in 6 .. 14 loop
            Read (N);
            Startup (J) := N;
         end loop;
         Startup (15) := 1;
      end if;
      Control (8, PC, 20 + 2 * (Offset + Word (I)), 0, 0, R);
      Require (R.Status = 0);
      Id := R.Value;
      Actors (I).Id := Id;
      if Platform.Apple and then Seeded then
         Startup := (others => 0);
         Call (20, Id, 5);
         Call (20, Id, 6);
      end if;
      if I = 0 then
         Call (9, Id, 14, 16#400C_4000#, 1);
         Call (9, Id, 15, 16#400C_5000#, 0);
         Call (20, Id);
         --  The issuer itself did not acquire the right to arm the line.
         Control (21, 0, 0, 0, 0, R);
         Require (R.Status = 1);
      else
         --  The boot resource is already pinned. No second mapping.
         Control (20, Id, 0, 0, 0, R);
         Require (R.Status = 1);
         N := 8 + 2 * Word (I - 1);
         Call (9, Id, N, 16#400B_0000#, 0);
         Call (9, Id, N + 1, 16#400B_1000#, 1);
         Call (10, Actors (I - 1).Id, 1, Id);
         Call (10, Id, 0, Actors (I - 1).Id);
      end if;
      if I < Channel'Last then
         N := 8 + 2 * Word (I);
         Call (9, Id, N, 16#400B_2000#, 1);
         Call (9, Id, N + 1, 16#400B_3000#, 0);
      end if;
      if Volume and I = Channel'Last then
         --  A single writer per page. No NIC or protocol actor has a map.
         Store (Outbox, 0);
         for Kind in Word range 1 .. 2 loop
            Call (20, Id, Kind);
            Control (20, Actors (1).Id, Kind, 0, 0, R);
            Require (R.Status = 1);
         end loop;
         Call (9, Id, 0, 16#400B_2000#, 1);
         Call (9, Id, 1, 16#400B_3000#, 0);
      end if;
      Admit (Second_Group (I), Id, CPUs);
   end Install;

   procedure Settle is
      R : Report;
   begin
      Publish (Work_Queues.Upper, CPUs);
      Drain;
      Empty := False;
      for I in Channel loop
         Control (12, Actors (I).Id, 0, 0, 0, R);
         Require (R.Status = 0 and R.Value in 2 .. 3 and R.Left <= Actors (I).Grant);
         Actors (I).Left := R.Left;
         if Offset /= 0 and R.Left = 0 then Desk_Book.Settle (Offset + Word (I), 0); end if;
         Empty := Empty or R.Left = 0;
      end loop;
   end Settle;

   --  Only the issuer and the fifth actor share these two pages.
   --  A network wakeup never schedules the bookkeeper.
   To_Book : constant Word := Shared + 2 * 4096;
   From_Book : constant Word := Shared + 3 * 4096;
   Keeper, Sequence, Credit, Recoveries, Issued : Word := 0;
   Boot : constant Word := 1;
   Renew : constant Word := 2;
   Retire : constant Word := 3;
   --  Only the private benchmark boot profile authorizes automatic
   --  renewal. Each transaction still goes through the guest ledger.
   Allowance : Natural range 0 .. 16 := 0;
   Quantum : constant Word := 250_000_000;
   Second : constant Word := 1_000_000_000;

   procedure Open_Book (PC : Word) is
      R : Report;
   begin
      Require (PC /= 0 and Hz in 1_000_000 .. 8_000_000_000);
      Startup := (1, 48, 5, 0, Hz, 5, others => 0);
      Control (8, PC, 28, 0, 0, R);
      Require (R.Status = 0);
      Keeper := R.Value;
      Store (To_Book, 0);
      Store (From_Book, 0);
      Call (9, Keeper, 2, 16#400B_3000#, 0);
      Call (9, Keeper, 3, 16#400B_2000#, 1);
      for Kind in Word range 3 .. 4 loop
         Call (20, Keeper, Kind);
         Control (20, Actors (3).Id, Kind, 0, 0, R);
         Require (R.Status = 1);
      end loop;
      Admit (0, Keeper, CPUs);
      Credit := Hz / 1000;
      Issued := Credit;
      Call (11, Keeper, Credit);
   end Open_Book;

   procedure Account (Op : Word; Amount : Word := Quantum; Eligible : Mask := Lower) is
      R : Report;
      Recovered : Boolean := False;
      Selected, Charge : Word := 0;
      Ack, Result : Word;
      Ticks : constant Word := Amount * Hz / Second;
   begin
      if Hz = 0 then Fail; end if;
      for I in Channel loop
         if Op /= Renew or (Actors (I).Left = 0 and (Eligible and Bit (I)) /= 0) then
            Selected := Selected or Bit (I);
            if Op /= Boot and Actors (I).Left = 0 then
               Charge := Load (From_Book + 40 + 40 * Word (I));
            elsif Op /= Boot then
               Charge := (Actors (I).Grant - Actors (I).Left) * Second;
               Charge := (Charge + Hz - 1) / Hz;
            end if;
            Store (To_Book + 24 + 8 * Word (I), Charge);
         end if;
      end loop;
      if Selected = 0 then return; end if;
      Store (To_Book + 8, Op);
      Store (To_Book + 16, Amount);
      Store (To_Book + 56, Selected);
      Sequence := Sequence + 1;
      Store (To_Book, Sequence);
      Call (17, Keeper);
      --  At most one independent 250 ms recovery grant per authorized
      --  operation. Resume the same saved PC, never submit a second debit.
      for Pass in 1 .. 2 loop
         if Credit = 0 then
            Credit := Keeper_Policy.Reserve (Hz, Credit, Recovered);
            Require (Credit /= 0);
            Recovered := True;
            Issued := Issued + Credit;
            Recoveries := Recoveries + 1;
            Call (11, Keeper, Credit);
         end if;
         Publish (Bit (0), CPUs);
         Drain;
         Control (12, Keeper, 0, 0, 0, R);
         Require (R.Status = 0 and R.Value in 2 .. 3 and R.Left <= Credit);
         Credit := R.Left;
         Ack := Load (From_Book);
         exit when Credit /= 0 or Ack = Sequence;
         exit when Recovered;
      end loop;
      --  Fail closed on disk failure or a stuck bookkeeper.
      Result := Load (From_Book + 8);
      Require (Ack = Sequence and Result = 1);
      if Op /= Retire then
         for I in Channel loop
            if (Selected and Bit (I)) /= 0 then
               Result := Load (From_Book + 40 + 40 * Word (I));
               Require (Result = Amount);
               Call (11, Actors (I).Id, Ticks);
               Actors (I).Grant := Ticks;
            end if;
         end loop;
         Settle;
      end if;
   end Account;

   --  An IRQ can also wake Drain or the serial actor. Observe its sequence
   --  again after any such wait, before committing to another idle wait.
   procedure Events is
      R : Report;
   begin
      loop
         Control (22, 0, 0, 0, 0, R);
         Require (R.Status = 0);
         exit when Seen = R.Value;
         Seen := R.Value;
         Call (17, Actors (0).Id);
         Settle;
         while Volume and Empty and Allowance > 0 loop
            Allowance := Allowance - 1;
            Account (Renew);
         end loop;
      end loop;
   end Events;

   procedure Read (Value : out Word; Online : Boolean := False; Count : Word := 8) is
      V : Word;
      Ready : Boolean;
   begin
      Value := 0;
      for I in 0 .. 7 loop
         exit when Word (I) >= Count;
         if Online and not Platform.Apple and Port.Available = 0 then
            loop
               Poll (Port, Ready);
               Events;
               exit when Ready;
               Call (14, 0);
            end loop;
         end if;
         Receive (Port, V);
         Value := Value or V * 2 ** (8 * I);
      end loop;
   end Read;

   procedure Sample (Want : Word; Collect : Boolean) is
      Frames, V, Length : Word;
   begin
      loop
         Events;
         Frames := Load (Status_Page + 8);
         --  The desktop issues Collect only after injecting a test reply
         --  or observing a completed LAN reply in an ordinary sample.
         --  A sample itself must never wait for the other machine.
         exit when Empty or (if Collect and Offset /= 0 then Frames > Want else Frames >= Want);
         Call (14, 0);
      end loop;
      Put (0); Put (if Offset = 0 then Ticket else Ethernet);
      V := Stamp;
      Put (V); Put (Seen);
      for A of Actors loop Put (A.Left); end loop;
      Put (Port.Cutoffs); Put (Port.Renewals); Put (Port.Id); Put (CPUs);
      Put (Frames);
      V := Load (Status_Page + 16);
      Put (V);
      Put (Port.Turns);
      for K in Word range 1 .. CPUs - 1 loop
         V := Load (Box (K) + 16);
         Put (V);
      end loop;
      if Volume then
         for I in Channel loop
            V := Load (From_Book + 48 + 40 * Word (I));
            Put (V); Put (Actors (I).Grant);
         end loop;
      end if;
      if Collect and Frames > Want then
         Length := Load (Status_Page + 24);
         Require (Length <= 1472);
         Put (Length);
         for K in Word range 1 .. (Length + 7) / 8 loop
            V := Load (Status_Page + 24 + 8 * K);
            Put (V);
         end loop;
      end if;
   end Sample;

   procedure Open (Serial : in out Link; Rate, Count : Word; With_Desktop, With_Volume : Boolean;
                   With_Mailbox : Boolean := False) is
      Size, PC, Reason : Word;
      Seeded : Boolean;
      Selected : Space_Loader.Choice;
      Name : Desk_Book.Label;
      Owner : Boolean;
   begin
      Port := Serial;
      Hz := Rate;
      Empty := True;
      Seen := 0;
      CPUs := Count;
      Offset := (if With_Desktop then 4 else 0);
      Volume := With_Volume;
      Require (not With_Mailbox or (Platform.Apple and not With_Desktop and not Volume));
      Sent := 0;
      if Platform.Apple and With_Desktop then
         Require (not Volume);
         Read (Size);
         Require (Size <= 1);
         Serial := Port;
         if Size = 0 then return; end if;
      end if;
      Enabled := True;
      if Volume then
         Require (not With_Desktop);
         Read (Size); Store (Inbox, Size);
         Read (Size); Store (Inbox + 8, Size);
      end if;
      for K in Word range 0 .. 4095 loop Store (Base + K * 8, 0); end loop;
      for I in Channel loop
         Seeded := False;
         if With_Desktop then
            Space_Loader.Boot (4 + Word (I), Selected, Name, Owner, Reason, PC);
            if PC = 0 then Put (0); Flush (Port); Fail; end if;
         else
            Read (Size);
            if Platform.Apple and then I = 2 and then Size = 0 then
               Seeded := True;
               Read (Size);
            end if;
            Receive_Image (Port, Size, PC);
         end if;
         Install (I, PC, Seeded);
         if With_Mailbox and I = Channel'Last then
            Store (Outbox, 0);
            Store (Inbox, 0);
            Call (9, Actors (I).Id, 0, 16#400B_2000#, 0);
            Call (9, Actors (I).Id, 1, 16#400B_3000#, 1);
         end if;
         Put (Offset + Word (I + 1));
      end loop;
      if Volume then
         Read (Size);
         Receive_Image (Port, Size, PC);
         Open_Book (PC);
         Read (Size);
         if Size > 2 or Hz = 0 then Fail; end if;
         Allowance := (if Size = 2 then 16 else 0);
         --  The starvation fixture starts each actor with a single tick.
         Account (Boot, (if Size = 1 then (Second + Hz - 1) / Hz else Quantum));
      end if;
      Serial := Port;
   end Open;

   procedure Read_Command (Serial : in out Link; Msg : out Message) is
   begin
      Port := Serial;
      Msg := (others => 0);
      loop
         for W of Msg loop Read (W, True); end loop;
         exit when not Platform.Apple or Msg (0) /= 16#4341_4445_5456_534B#;
         if Msg (1) = Port.Id and Port.Generation < 16_383 then
            Port.Interrupt_Next := 1;
         end if;
         Put (Port.Id);
         Flush (Port);
         Put (Port.Id);
         Put (Port.Generation + 1);
         Flush (Port);
      end loop;
      if Platform.Apple and Enabled then Events; end if;
      Serial := Port;
   end Read_Command;

   procedure Open_Storage (Serial : in out Link) is
      Size, PC, Id : Word;
      R : Report;
   begin
      Port := Serial;
      Require (not Volume and Offset = 0 and Hz > 0);
      Store (To_Book, 0);
      Store (From_Book, 0);
      Store (Line_In, 0);
      Store (Line_Out, 0);
      for J in Word range 4 .. 5 loop Store (Shared + 4096 * J + 1280, 0); end loop;
      for I in Storage'Range loop
         Read (Size);
         Receive_Image (Port, Size, PC);
         Require (PC /= 0);
         Startup := (1, 48, 5 + Word (I), 0, Hz, 5 + Word (I), others => 0);
         Control (8, PC, 28 + 2 * Word (I), 0, 0, R);
         Require (R.Status = 0);
         Id := R.Value;
         Storage (I) := Id;
         if I = 0 then
            Call (9, Id, 2, 16#400B_3000#, 0);
            Call (9, Id, 3, 16#400B_2000#, 1);
            Call (9, Id, 4, 16#400B_1000#, 1);
            Call (9, Id, 5, 16#400B_0000#, 0);
            Call (9, Id, 0, 16#400C_4000#, 1);
         elsif I = 1 then
            Call (9, Id, 4, 16#400B_3000#, 0);
            Call (9, Id, 5, 16#400B_2000#, 1);
            Call (10, Storage (0), 0, Id);
            Call (10, Id, 1, Storage (0));
            Call (20, Id, 2);
         else
            --  Only the REPL has the console pair and the owner's
            --  endpoint to the Space. No device or HTTP mappings.
            Call (9, Id, 6, 16#400B_0000#, 0);
            Call (9, Id, 7, 16#400B_1000#, 1);
            Call (9, Id, 2, 16#400B_2000#, 1);
            Call (9, Id, 3, 16#400B_3000#, 0);
            Call (10, Id, 0, Storage (0));
            Call (10, Storage (0), 1, Id);
            Call (20, Id, 1);
         end if;
         Admit (I, Id, CPUs);
         Call (11, Id, Hz);
         Put (5 + Word (I));
      end loop;
      Serial := Port;
   end Open_Storage;

   procedure Submit (Serial : in out Link; Size : Word) is
      V, Head, Length, Completed : Word;
   begin
      Port := Serial;
      V := Load (Line_Out);
      Require (V = Sent and Sent < Word'Last and Size <= 2048);
      for K in Word range 1 .. (Size + 7) / 8 loop
         Read (V, True, Size - (K - 1) * 8);
         Store (Line_In + 8 + 8 * K, V);
      end loop;
      Sent := Sent + 1;
      Store (Line_In + 8, Size);
      Store (Line_In, Sent);
      Call (17, Storage (2));
      Publish (Bit (0) or Bit (1) or Bit (2), CPUs);
      Drain;
      --  The REPL can run out of credit after a successful commit.
      --  Refresh HTTP even when no terminal reply was produced.
      Completed := Load (Line_Out);
      Head := Load (Outbox);
      V := Load (Inbox);
      if Head /= V then
         Call (17, Actors (Channel'Last).Id);
         Settle;
         V := Load (Inbox);
         Require (V = Head);
         V := Load (Inbox + 8);
         Require (V = Head);
      end if;
      Put (Sent);
      Put (Head);
      if Completed = Sent then
         Length := Load (Line_Out + 8);
         Require (Length in 3 .. 4080);
      else
         --  No fresh result. Never replay an earlier prompt.
         Length := 0;
      end if;
      Put (Length);
      for K in Word range 1 .. (Length + 7) / 8 loop
         V := Load (Line_Out + 8 + 8 * K);
         Put (V);
      end loop;
      Serial := Port;
   end Submit;

   procedure Execute (Serial : in out Link; Msg : Message) is
      Size, V : Word;
      Which : Channel;
   begin
      Port := Serial;
      Require (Enabled);
      if Volume and Msg (4) = Mailbox and Msg (3) in 1 .. 4 then
         Events;
         case Msg (3) is
            when 2 => Account (Renew);
            when 3 => Account (Renew, Eligible => 7); -- interface
            when 4 => Account (Renew, Eligible => Bit (3)); -- service
            when others => null;
         end case;
         Put (23 * 8);
         Put (Issued); Put (Credit); Put (Recoveries);
         for K in Word range 0 .. 19 loop
            V := Load (From_Book + 16 + 8 * K);
            Put (V);
         end loop;
         Serial := Port;
         return;
      elsif Msg (2) /= 0 then
         Require (not Volume);
         if Msg (2) not in 1 .. 4 then Fail; end if;
         Which := Channel (Msg (2) - 1);
         if Offset /= 0 then
            Desk_Book.Issue (Offset + Word (Which), Actors (Which).Id, Msg (3));
         else
            Call (11, Actors (Which).Id, Msg (3));
         end if;
         Actors (Which).Grant := Msg (3);
         Settle;
      elsif Volume and Msg (4) = Mailbox then
         --  Read-only telemetry from a settled actor. No disk traffic
         --  crosses this channel, even during journal recovery.
         Events;
         Size := Load (Outbox);
         Require (Size <= 256);
         Put (Size);
         for K in Word range 1 .. (Size + 7) / 8 loop
            V := Load (Outbox + 8 * K);
            Put (V);
         end loop;
         Serial := Port;
         return;
      elsif Msg (4) not in 0 | Word'Last then
         --  The paired client submits application bytes, never a frame.
         Size := (Msg (4) and not Port_Mask) - 1;
         Require (Size <= 1472);
         for K in Word range 1 .. (Size + 7) / 8 loop
            Read (V, True, Size - (K - 1) * 8);
            Store (Request + 8 + 8 * K, V);
         end loop;
         Store (Request + 8, Msg (4));
         Store (Request, Msg (1) + 1);
         Call (17, Actors (0).Id);
         Settle;
      end if;
      Sample (Msg (1), Msg (4) = Word'Last);
      Serial := Port;
   end Execute;

   procedure Exchange (Data : in out Packet; Length : in out Word) is
      Prior, Frames : Word;
   begin
      if not Enabled or Volume or Offset /= 0 or Empty or Length not in 38 .. 1472
        or (Data (1) and 16#FFFF_FFFF#) /= 16#2031_5343#
      then
         Fail;
      end if;
      Prior := Load (Status_Page + 8);
      for I in 1 .. Natural ((Length + 7) / 8) loop
         Store (Request + 8 + Word (I) * 8, Data (I));
      end loop;
      Store (Request + 8, 2 * 65536 + Length + 1);
      Store (Request, Prior + 1);
      Call (17, Actors (0).Id);
      Settle;
      loop
         Events;
         Require (not Empty);
         Frames := Load (Status_Page + 8);
         exit when Frames /= Prior;
         Call (14, 0);
      end loop;
      Length := Load (Status_Page + 24);
      if Frames /= Prior + 1 or Length not in 38 .. 1472 then Fail; end if;
      for I in 1 .. Natural ((Length + 7) / 8) loop
         Data (I) := Load (Status_Page + 24 + Word (I) * 8);
      end loop;
   end Exchange;

   procedure Close (Serial : in out Link) is
      V : Word;
      R : Report;
   begin
      if not Enabled then return; end if;
      Port := Serial;
      --  Shutdown refunds the last grant only. The device remains pinned
      --  until the VM resets it, even after its execution has been retired.
      for I in Channel loop
         Control (13, Actors (I).Id, 0, 0, 0, R);
         Require (R.Status = 0 and R.Value <= Actors (I).Left);
         if Offset /= 0 then Desk_Book.Settle (Offset + Word (I), R.Value); end if;
         Actors (I).Left := R.Value;
         Put (Offset + Word (I + 1)); Put (0); Put (0); Put (0);
         Put (Actors (I).Grant - R.Value); Put (R.Value);
         V := Load (Home (Second_Group (I)));
         Put (V); Put (R.Tag); Put (0); Put (0);
      end loop;
      if Storage (0) /= 0 then
         for Id of Storage loop
            Control (13, Id, 0, 0, 0, R);
            Require (R.Status = 0 and R.Value <= Hz);
            Put (Hz - R.Value); Put (R.Value);
         end loop;
      end if;
      if Volume then
         Account (Retire);
         Control (13, Keeper, 0, 0, 0, R);
         Require (R.Status = 0 and R.Value = Credit);
         Put (Sequence);
      end if;
      Serial := Port;
   end Close;
end Network;
