with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Vsock;
with Buffer_Window; use Buffer_Window;

--  One producer and one consumer. Publication and completion use separate
--  single-writer pages. Only the initial actor talks to the host.
procedure Buffer_Trial (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   Request : constant Word := Shared;
   Answer  : constant Word := Shared + 4096;
   Config  : constant Word := Shared + 8192;
   subtype Mode is Word range 1 .. 4;
   Register_IO : constant := 2;
   Ring : constant := 3;
   Move : constant := 4;
   subtype Size is Word range 1 .. 131072;
   Sizes : constant array (1 .. 5) of Size := (1, 8, 512, 8192, 131072);
   Rounds : constant := 32;
   Limit : constant Word := Hz * 20;
   procedure Await (Address, Expected : Word) is
      V : Word;
   begin
      loop
         V := Load (Address);
         exit when V = Expected;
      end loop;
   end Await;
   procedure Resume (Id : Word) is
      R : Report;
   begin
      Control (4, Id, Limit, 0, 0, R);
      Require (R.Status = Paused);
   end Resume;
   procedure Put (V : Word) is
      R : Report;
   begin
      loop
         Control (26, 0, V, 0, 0, R);
         exit when R.Status /= 7;
      end loop;
      Require (R.Status = 0);
   end Put;
   procedure Get (V : out Word) is
      R : Report;
   begin
      loop
         Control (26, 1, 0, 0, 0, R);
         exit when R.Status /= 7;
      end loop;
      Require (R.Status = 0);
      V := R.Value;
   end Get;
   --  Every request contains N consecutive words. Both sides check the
   --  protocol, and the caller verifies every returned sum.
   procedure Exercise (Kind : Mode; Producer, Remote : Boolean; Peer : Word) is
      Seq : Word := 0;
      procedure Traffic (N : Size; Width, Count : Word)
        with Pre => Width in 1 .. 8 and N * Width <= 262144 and Count >= Width
      is
         Total, V : Word;
         procedure Check (Slot, Id : Word) is
            Sum : Word;
         begin
            Await (Answer + Slot * 128, Id);
            Sum := Load (Answer + Slot * 128 + 8);
            Require (Sum = N * Id + N * (N - 1) / 2);
         end Check;
      begin
         for M in Word range 0 .. Count - 1 loop
            declare
               Slot : constant Word := M mod Width;
               Base : constant Word := Slot * N;
            begin
               if Base > 262144 - N then Fail; end if;
               Seq := Seq + 1;
               if Kind = Register_IO then
                  Total := 0;
                  for J in Word range 0 .. N - 1 loop
                     if Producer then
                        Put (Seq + J);
                        if not Remote then Resume (Peer); end if;
                     else
                        Get (V);
                        Total := Total + V;
                        if J = N - 1 then Put (Total); end if;
                        if not Remote then Pause_Turn; end if;
                     end if;
                  end loop;
                  if Producer then
                     Get (V);
                     Require (V = N * Seq + N * (N - 1) / 2);
                  end if;
               elsif Producer then
                  --  Wait only for the slot about to be reused.
                  if M >= Width then Check (Slot, Seq - Width); end if;
                  for J in Word range 0 .. N - 1 loop
                     Data (Base + J) := Seq + J;
                  end loop;
                  if Kind = Move then Call (25, 2 * Seq - 1); end if;
                  Store (Request + Slot * 128, Seq);
                  if not Remote and Slot = Width - 1 then Resume (Peer); end if;
               else
                  Await (Request + Slot * 128, Seq);
                  Total := 0;
                  for J in Word range 0 .. N - 1 loop
                     V := Data (Base + J);
                     Total := Total + V;
                  end loop;
                  if Kind = Move then Call (25, 2 * Seq); end if;
                  Store (Answer + Slot * 128 + 8, Total);
                  Store (Answer + Slot * 128, Seq);
                  if not Remote and Slot = Width - 1 then Pause_Turn; end if;
               end if;
            end;
         end loop;
         if Producer and Kind /= Register_IO then
            for Slot in Word range 0 .. Width - 1 loop
               Check (Slot, Seq - Width + Slot + 1);
            end loop;
         end if;
      end Traffic;
      Width, Batches, A, B : Word;
   begin
      for K in Sizes'Range loop
         declare
            N : constant Size := Sizes (K);
         begin
            Width := (if Kind = Ring then Word'Min (8, 262144 / N) else 1);
            Batches := (if Kind = Register_IO then Word'Max (1, 2048 / N)
                        else Word'Max (8, Word'Min (8192, 1048576 / N) / Width));
            Traffic (N, Width, Width);
            A := Stamp;
            Traffic (N, Width, Width * Batches);
            B := Stamp;
            if Producer then
               Store (Request + 2048 + Word (K) * 16, Width * Batches);
               Store (Request + 2056 + Word (K) * 16, B - A);
            end if;
         end;
      end loop;
   end Exercise;

   procedure Drive is
      Tag : constant Word := Load (16#4010_3000#);
      R : Report;
      Source, Dest, V : Word;
   begin
      Require (Grant = Period and CPUs >= 4);
      Vsock.Init;

      Control (1, 1, 0, 0, Limit, R);
      Require (R.Status = 0);
      Source := R.Value;
      Control (1, 2, 0, 0, Limit, R);
      Require (R.Status = 0);
      Dest := R.Value;
      for I in Word range 0 .. 2 loop
         Call (9, Source, I, Shared + I * 4096, Boolean'Pos (I = 0));
         Call (9, Dest, I, Shared + I * 4096, Boolean'Pos (I = 1));
      end loop;
      Store (Config, Tag);
      Store (Config + 8, Dest);
      Call (3, Dest, Source);
      Call (24, Source, Dest, (if Tag mod 10 = Register_IO then 2
                              elsif Tag mod 10 = Move or Tag = 0 then 1 else 0));

      if Tag = 0 then
         --  Warm on the far CPU. Move on CPU 0. Resume the *same* live
         --  sender on the far CPU, and require a real write fault.
         for Step in Word range 1 .. Rounds loop
            Call (7, Source, CPUs - 1, Limit);
            Await (Request + 24, Step);
            loop
               Control (4, Source, Limit, 0, 0, R);
               exit when R.Status /= 7;
            end loop;
            Require (R.Status = Paused);
            Resume (Dest);
         end loop;
         Call (7, Source, CPUs - 1, Limit);
         loop
            Control (5, Source, 0, 0, 0, R);
            exit when R.Status /= 7;
         end loop;
         Require (R.Status = 5);
         Resume (Dest);
      else
         if Tag > 10 then Call (7, Dest, CPUs - 1, Limit); end if;
         Resume (Source);
      end if;
      Vsock.Transmit (1, 0);
      Vsock.Transmit (13, 0);
      Vsock.Transmit (Tag, 0);
      Vsock.Transmit (Hz, 0);
      Vsock.Transmit (CPUs, 0);
      for K in Word range 2 .. 11 loop
         V := Load (Request + 2048 + K * 8);
         Vsock.Transmit (V, Boolean'Pos (K = 11));
      end loop;
      for K in Word range 0 .. 15 loop
         V := Vsock.Octet;
         Require (V = Boolean'Pos (K = 0));
      end loop;
   end Drive;
   Tag, V, Peer : Word;
   R : Report;
begin
   if Role = 0 then Drive; return; end if;
   Tag := Load (Config);
   Peer := Load (Config + 8);
   if Tag /= 0 then
      V := Core;
      Require (V = (if Role = 1 or Tag <= 10 then 0 else CPUs - 1));
      if Tag mod 10 not in Mode then Fail; end if;
      Exercise (Tag mod 10, Role = 1, Tag > 10, Peer);
      Pause_Turn;
   elsif Role = 1 then
      for Step in Word range 1 .. Rounds loop
         V := Core;
         Require (V = CPUs - 1);
         if Step > 1 then
            --  Owner again, but the original transfer cannot be repeated.
            Control (25, 1, 0, 0, 0, R);
            Require (R.Status = 1);
            V := Data (0);
            Require (V = 199 + Step);
         end if;
         Data (0) := 100 + Step;
         Data (Index'Last) := 101 + Step;
         Store (Request + 24, Step);
         Pause_Turn;
         V := Core;
         Require (V = 0);
         Call (25, 2 * Step - 1);
         Control (25, 2 * Step, 0, 0, 0, R);
         Require (R.Status = 1);
         Pause_Turn;
      end loop;
      V := Core;
      Require (V = CPUs - 1);
      Store (Request + 16, V);
      Data (0) := 999;
      Call (2, 0);
   else
      for Step in Word range 1 .. Rounds loop
         V := Data (0);
         Require (V = 100 + Step);
         V := Data (Index'Last);
         Require (V = 101 + Step);
         Control (25, 1, 0, 0, 0, R);
         Require (R.Status = 1);
         Data (0) := 200 + Step;
         if Step < Rounds then Call (25, 2 * Step); end if;
         Pause_Turn;
      end loop;
      V := Data (0);
      Require (V = 200 + Rounds);
      V := Load (Request + 16);
      Require (V = CPUs - 1);
      Pause_Turn;
   end if;
end Buffer_Trial;
