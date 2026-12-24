with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Receive_Image;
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
   Returned : Word := 0;
   Seen : Word := 0;
   Empty : Boolean := True;

   procedure Put (V : Word) is
   begin
      Send (Port, V);
   end Put;

   procedure Install (I : Channel; PC : Word) is
      Id, N : Word;
      R : Report;
   begin
      Require (PC /= 0);
      Startup := (1, 48, Offset + Word (I + 1), 0, Hz, Offset + Word (I + 1), others => 0);
      Control (8, PC, 20 + 2 * (Offset + Word (I)), 0, 0, R);
      Require (R.Status = 0);
      Id := R.Value;
      Actors (I).Id := Id;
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
      if Offset = 0 and I = Channel'Last then
         --  A single writer per page. No NIC or protocol actor has a map.
         Store (Outbox, 0); Store (Inbox, 0); Returned := 0;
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
      for A of Actors loop
         Control (12, A.Id, 0, 0, 0, R);
         Require (R.Status = 0 and R.Value in 2 .. 3 and R.Left <= A.Grant);
         A.Left := R.Left;
         Empty := Empty or R.Left = 0;
      end loop;
   end Settle;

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
      end loop;
   end Events;

   procedure Read (Value : out Word; Online : Boolean := False; Count : Word := 8) is
      V : Word;
      Ready : Boolean;
   begin
      Value := 0;
      for I in 0 .. 7 loop
         exit when Word (I) >= Count;
         if Online and Port.Available = 0 then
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

   procedure Open (Serial : in out Link; Rate, Count : Word; With_Desktop : Boolean) is
      Size, PC : Word;
   begin
      Port := Serial;
      Hz := Rate;
      Empty := True;
      Seen := 0;
      CPUs := Count;
      Offset := (if With_Desktop then 4 else 0);
      for K in Word range 0 .. 4095 loop Store (Base + K * 8, 0); end loop;
      for I in Channel loop
         Read (Size);
         Receive_Image (Port, Size, PC);
         Install (I, PC);
         Put (Offset + Word (I + 1));
      end loop;
      Serial := Port;
   end Open;

   procedure Read_Command (Serial : in out Link; Msg : out Message) is
   begin
      Port := Serial;
      for W of Msg loop Read (W, True); end loop;
      Serial := Port;
   end Read_Command;

   procedure Execute (Serial : in out Link; Msg : Message) is
      Size, V : Word;
      Which : Channel;
   begin
      Port := Serial;
      if Msg (2) /= 0 then
         if Msg (2) not in 1 .. 4 then Fail; end if;
         Which := Channel (Msg (2) - 1);
         Call (11, Actors (Which).Id, Msg (3));
         Actors (Which).Grant := Msg (3);
         Settle;
      elsif Offset = 0 and Msg (4) in Mailbox .. Mailbox + 1472 then
         --  Local storage adapter. A poll never waits for a packet or
         --  grants CPU. Only an answer wakes the parked application.
         Size := Msg (4) - Mailbox;
         if Size > 0 then
            V := Load (Outbox);
            Require (V = Returned + 1);
            for K in Word range 1 .. (Size + 7) / 8 loop
               Read (V, True, Size - (K - 1) * 8);
               Store (Inbox + 8 + 8 * K, V);
            end loop;
            Store (Inbox + 8, Size);
            Returned := Returned + 1;
            Store (Inbox, Returned);
            Call (17, Actors (Channel'Last).Id);
            Settle;
         end if;
         Events;
         V := Load (Outbox);
         if V = Returned + 1 then
            Size := Load (Outbox + 8);
            Require (Size in 1 .. 1472);
            Put (Size);
            for K in Word range 1 .. (Size + 7) / 8 loop
               V := Load (Outbox + 8 + 8 * K);
               Put (V);
            end loop;
         else
            Put (if Empty then Word'Last else 0);
         end if;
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

   procedure Close (Serial : in out Link) is
      V : Word;
      R : Report;
   begin
      Port := Serial;
      --  Shutdown refunds the last grant only. The device remains pinned
      --  until QEMU resets it, even after its execution has been retired.
      for I in Channel loop
         Control (13, Actors (I).Id, 0, 0, 0, R);
         Require (R.Status = 0 and R.Value <= Actors (I).Left);
         Put (Offset + Word (I + 1)); Put (0); Put (0); Put (0);
         Put (Actors (I).Grant - R.Value); Put (R.Value);
         V := Load (Home (Second_Group (I)));
         Put (V); Put (R.Tag); Put (0); Put (0);
      end loop;
      Serial := Port;
   end Close;
end Network;
