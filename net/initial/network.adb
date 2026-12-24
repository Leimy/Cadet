with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Receive_Image;
with Work_Queues; use Work_Queues;

--  User-mode owner. A turn, a notification and a credit grant are
--  independent. A peripheral interrupt is never permission to spend.
procedure Network (Hz, CPUs : Word) with SPARK_Mode is
   Port : Link := (others => 0);
   type Actor is record
      Id, Grant, Left : Word;
   end record;
   Actors : array (Channel) of Actor := (others => (0, 0, 0));
   Status_Page : constant Word := Shared + 6 * 4096;
   Request : constant Word := Shared + 7 * 4096;
   Ticket : constant Word := Word'Last - 8;
   Upper : constant Word := 65536;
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
      Startup := (1, 48, Word (I + 1), 0, Hz, Word (I + 1), others => 0);
      Control (8, PC, 20 + 2 * Word (I), 0, 0, R);
      Require (R.Status = 0);
      Id := R.Value;
      Actors (I).Id := Id;
      if I = 0 then
         Call (9, Id, 6, 16#400C_4000#, 1);
         Call (9, Id, 7, 16#400C_5000#, 0);
         Call (20, Id);
         --  The issuer itself did not acquire the right to arm the line.
         Control (21, 0, 0, 0, 0, R);
         Require (R.Status = 1);
      else
         --  The boot resource is already pinned. No second mapping.
         Control (20, Id, 0, 0, 0, R);
         Require (R.Status = 1);
         N := 2 * Word (I - 1);
         Call (9, Id, N, 16#400B_0000#, 0);
         Call (9, Id, N + 1, 16#400B_1000#, 1);
         Call (10, Actors (I - 1).Id, 1, Id);
         Call (10, Id, 0, Actors (I - 1).Id);
      end if;
      if I < Channel'Last then
         N := 2 * Word (I);
         Call (9, Id, N, 16#400B_2000#, 1);
         Call (9, Id, N + 1, 16#400B_3000#, 0);
      end if;
      Admit (I, Id, CPUs);
   end Install;

   procedure Settle is
      R : Report;
   begin
      Publish (15, CPUs);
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
         exit when Empty or Frames >= Want;
         Call (14, 0);
      end loop;
      Put (0); Put (Ticket);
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

   Msg : Words (0 .. 4);
   Size, V, PC : Word;
   Which : Channel;
   R : Report;
begin
   Require (CPUs in 4 .. 36 and Hz >= 1000);
   for K in Word range 0 .. 4095 loop Store (Shared + K * 8, 0); end loop;
   Port.Id := Load (Queues);
   Put (16#4341_4445_544E_08#); Put (CPUs); Put (Hz);
   Read (V);
   Require (V = Word'Last);
   for I in Channel loop
      Read (Size);
      Receive_Image (Port, Size, PC);
      Install (I, PC);
      Put (Word (I + 1));
   end loop;
   Put (16#4341_4445_544E_02#);
   Put (16#4341_4445_540F#); Put (Hz); Put (183);
   loop
      for W of Msg loop Read (W, True); end loop;
      exit when Msg (0) = 0;
      Require (Msg (0) = Ticket);
      if Msg (2) /= 0 then
         if Msg (2) not in 1 .. 4 then Fail; end if;
         Which := Channel (Msg (2) - 1);
         Call (11, Actors (Which).Id, Msg (3));
         Actors (Which).Grant := Msg (3);
         Settle;
      elsif Msg (4) not in 0 | Word'Last then
         --  The paired client submits application bytes, never a frame.
         Size := (Msg (4) and not Upper) - 1;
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
   end loop;
   --  Shutdown refunds the last grant only. The device remains pinned
   --  until QEMU resets it, even after its execution has been retired.
   for I in Channel loop
      Control (13, Actors (I).Id, 0, 0, 0, R);
      Require (R.Status = 0 and R.Value <= Actors (I).Left);
      Put (Word (I + 1)); Put (0); Put (0); Put (0);
      Put (Actors (I).Grant - R.Value); Put (R.Value);
      V := Load (Home (I));
      Put (V); Put (R.Tag); Put (0); Put (0);
   end loop;
   Flush (Port);
   Require (Port.Unsent = 0);
end Network;
