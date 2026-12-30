with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Vsock;
with Grants;

-- Disposable EL0 workload. Keep each request page single-writer and
-- map the opposite direction read-only. All times are guest counter ticks.
procedure IPC_Trial (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   subtype Lane is Word range 0 .. 9;
   subtype Phase is Word range 1 .. 5;
   type Ids is array (Lane) of Word;
   Clients, Servers : Ids := (others => 0);
   Start_Page : constant Word := Shared + 20 * 4096;
   Stats : constant Word := Shared + 21 * 4096;
   Request : constant Word := Shared;
   Answer : constant Word := Shared + 4096;
   Gate_Page : constant Word := Shared + 8192;
   function Base (I : Lane) return Word is (Shared + I * 8192);
   subtype Bin is Word range 0 .. 399;
   type Histogram is array (Bin) of Word;
   function Bucket (Ticks : Word) return Bin is
     (if Ticks < 256 then Ticks
      elsif Ticks < 1792 then 256 + (Ticks - 256) / 16
      elsif Ticks < 13824 then 352 + (Ticks - 1792) / 256
      else 399);
   procedure Await (Address, Expected : Word) is
      V : Word;
   begin
      loop
         V := Load (Address);
         exit when V = Expected;
      end loop;
   end Await;

   procedure Server is
      V : Word;
   begin
      loop
         V := Load (Request);
         if V /= 0 then Store (Answer, not V); end if;
         Pause_Turn;
      end loop;
   end Server;

   procedure Client (I : Lane) is
      Peer : constant Word := Load (Request + 8);
      Sequence : Word := 0;
      procedure Round (Mode : Phase) is
         R : Report;
         V : Word;
      begin
         case Mode is
            when 1 => null; -- counter and loop baseline
            when 2 => Notify_Peer (8); -- no such port, no lookup
            when 3 => Notify_Peer (0); -- valid port, latched signal
            when 4 | 5 =>
               if Mode = 5 then
                  Sequence := Sequence + 1;
                  Store (Request, Sequence);
               end if;
               Control (4, Peer, Hz, 0, 0, R);
               Require (R.Status = Paused);
               if Mode = 5 then
                  V := Load (Answer);
                  Require (V = not Sequence);
               end if;
         end case;
      end Round;
      H : Histogram;
      T, A, B, First, Last, Count, Sum : Word;
      K : Bin;
   begin
      T := Core;
      Require (T = I);
      for Mode in Phase loop
         if Mode > 1 then Await (Gate_Page, Mode); end if;
         H := (others => 0);
         for W in 1 .. 128 loop Round (Mode); end loop;
         Count := 0;
         Sum := 0;
         Store (Request + 16, Mode);
         if I = 0 then Pause_Turn; end if;
         Await (Gate_Page + 8, Mode);
         T := Load (Gate_Page + 16);
         loop
            First := Stamp;
            exit when First >= T;
         end loop;
         loop
            A := Stamp;
            Round (Mode);
            B := Stamp;
            K := Bucket (B - A);
            H (K) := H (K) + 1;
            Count := Count + 1;
            Sum := Sum + B - A;
            exit when B >= T + Hz / 50;
         end loop;
         Last := B;
         Store (Request + 32, Count);
         Store (Request + 40, First - T);
         Store (Request + 48, Last - T);
         Store (Request + 56, Sum);
         for J in Bin loop
            Store (Request + 64 + J * 8, H (J));
         end loop;
         Store (Request + 24, Mode);
         if I = 0 then Pause_Turn; end if;
      end loop;
   end Client;

   -- A separate periodic receiver can park in Keel. Spurious wakeups
   -- and early notifications cannot complete a request without its sequence.
   procedure Receiver is
      Seen, V, T : Word := 0;
   begin
      Store (Start_Page + 128, 1);
      loop
         V := Load (Start_Page + 256);
         if V = Seen then
            Call (14, 0);
         else
            T := Stamp;
            Store (Start_Page + 520, T);
            Store (Start_Page + 512, V);
            Seen := V;
         end if;
      end loop;
   end Receiver;

   Packet : Word := 0;
   procedure Header (Size : Word) is
   begin
      Packet := Packet + 1;
      Vsock.Transmit (Packet, 0);
      Vsock.Transmit (Size, 0);
   end Header;
   procedure Confirm is
      V, Expected : Word;
   begin
      for I in 0 .. 15 loop
         V := Vsock.Octet;
         Expected := (if I < 8 then (Packet / 2 ** (8 * I)) mod 256 else 0);
         Require (V = Expected);
      end loop;
   end Confirm;
   -- Link exactly the kernel's grants.o into this user image for a hot
   -- arithmetic microbenchmark. These copies have no kernel authority.
   procedure Accounting is
      Iterations : constant := 1_000_000;
      G : Grants.Grant;
      W : Grants.Window;
      A, B, Bill, Total : Word;
   begin
      Header (4);
      Vsock.Transmit (Iterations, 0);
      for Test in 1 .. 3 loop
         G := (0, 0, Iterations);
         W := (Iterations, (case Test is
                    when 1 => 0, when 2 => Iterations + 1, when others => 1), 0);
         Total := 0;
         A := Stamp;
         for I in Word range 1 .. Iterations loop
            Grants.Account (G, W, I, 1, Bill);
            Total := Total + Bill;
         end loop;
         B := Stamp;
         if Test = 3 then
            Require (Total = 0 and G.Left = Iterations);
         else
            Require (Total = Iterations and G.Left = 0);
         end if;
         Vsock.Transmit (B - A, Boolean'Pos (Test = 3));
      end loop;
      Confirm;
   end Accounting;

   procedure Wake_Test is
      R : Report;
      Id, T, A, B, Seq : Word := 0;
      Samples : array (1 .. 400) of Word := (others => 0);
   begin
      Control (1, 31, 1, 0, 1, R);
      Require (R.Status = 0);
      Id := R.Value;
      Call (18, Id, Hz, Hz, 1);
      loop
         Control (7, Id, 1, Hz, 0, R);
         exit when R.Status /= 7;
      end loop;
      Require (R.Status = 0);
      Await (Start_Page + 128, 1);
      for Test in Word range 6 .. 7 loop
         for J in 1 .. 420 loop
            if Test = 7 then
               T := Stamp;
               loop
                  A := Stamp;
                  exit when A - T >= Hz / 20_000;
               end loop;
            end if;
            Seq := Seq + 1;
            A := Stamp;
            Store (Start_Page + 256, Seq);
            Call (17, Id);
            Await (Start_Page + 512, Seq);
            B := Load (Start_Page + 520);
            Require (B >= A);
            if J > 20 then Samples (J - 20) := B - A; end if;
         end loop;
         Header (401);
         Vsock.Transmit (Test, 0);
         for J in Samples'Range loop
            Vsock.Transmit (Samples (J), Boolean'Pos (J = Samples'Last));
         end loop;
         Confirm;
      end loop;
   end Wake_Test;

   --  Separate, untimed boot. A remote guest CPU warms the old
   --  mapping. CPU 0 retires its ASID and reuses it on another root.
   Entry_PC : constant := 16#400A_1000#;
   Args : constant := 16#4012_0000#;
   procedure Mapping_Test is
      R : Report;
      Old, Next_Id, Spacer, Marker, V : Word;
      procedure Install (Tag, Value : Word; Id : out Word) is
      begin
         Store (16#4015_0000#, Value);
         Control (8, Entry_PC, Tag, 0, 0, R);
         Require (R.Status = 0);
         Id := R.Value;
         Call (11, Id, Hz);
      end Install;
      procedure Check_Local (Id, Expected : Word) is
      begin
         Control (4, Id, Hz, 0, 0, R);
         Require (R.Status = Expected);
      end Check_Local;
      procedure Remote (Id, Index, Expected : Word) is
      begin
         Call (7, Id, Index, Hz);
         loop
            Control (12, Id, 0, 0, 0, R);
            Require (R.Status = 0 and R.Tag = 16);
            exit when R.Value /= 0;
         end loop;
         Require (R.Value = Expected);
      end Remote;
   begin
      --  Stage our own text. A sealed ELF enters with X0 = Args.
      for J in Word range 0 .. 4095 loop
         V := Load (Entry_PC + J * 8);
         Store (16#4014_0000# + J * 8, V);
      end loop;
      for J in Word range 1 .. 32 loop
         Marker := 100 + J;
         Install (16, Marker, Old);
         Control (8, Entry_PC, 16, 0, 0, R);
         Require (R.Status = 7);
         Call (9, Old, 0, Request, 1);
         Remote (Old, CPUs - 1, 1);
         V := Load (Request);
         Require (V = Marker);
         Call (13, Old);
         Install (17, 0, Spacer);
         Install (16, Marker + 1, Next_Id);
         Require (Next_Id /= Old);
         --  Same VA and ASID, different page or narrower permission.
         if J mod 3 /= 0 then
            Call (9, Next_Id, 1, Request, Boolean'Pos (J mod 3 = 1));
         end if;
         Store (Answer, 0);
         Remote (Next_Id, CPUs - 1, (if J mod 3 = 1 then 1 else 4));
         V := Load (Request);
         Require (V = Marker);
         V := Load (Answer);
         Require (V = (if J mod 3 = 1 then Marker + 1 else 0));
         Call (13, Next_Id);
         Call (13, Spacer);
      end loop;
      --  Implicit tags follow the slot through collect and reissue.
      Control (1, 32, 0, 0, Hz, R);
      Require (R.Status = 0);
      Old := R.Value;
      Call (9, Old, 0, Request, 1);
      Check_Local (Old, 0);
      Call (5, Old);
      Control (1, 32, 0, 0, Hz, R);
      Require (R.Status = 0);
      Old := R.Value;
      Check_Local (Old, 5);
      Control (5, Old, 0, 0, 0, R);
      Require (R.Status = 5);
      Control (1, 33, 1, 0, 1, R);
      Require (R.Status = 0);
      Spacer := R.Value;
      Call (18, Spacer, Hz, Hz, 1);
      Control (1, 32, 0, 0, 1, R);
      Require (R.Status = 0);
      Old := R.Value;
      Call (9, Old, 0, Request, 1);
      Call (18, Old, Hz, Hz, Spacer);
      Store (Request + 8, Old);
      Check_Local (Spacer, Paused);
      Header (4);
      Vsock.Transmit (CPUs, 0);
      Vsock.Transmit (0, 0);
      Vsock.Transmit (32, 0);
      Vsock.Transmit (1, 1);
      Confirm;
   end Mapping_Test;

   procedure Drive (N : Word) with Pre => N in 1 .. 10 is
      R : Report;
      V, T : Word;
      Before, Acquires : Ids := (others => 0);
      procedure Dispatch is
      begin
         Control (4, Clients (0), Hz, 0, 0, R);
         Require (R.Status = Paused);
      end Dispatch;
   begin
      for I in Lane range 0 .. N - 1 loop
         Control (1, 1 + I, 0, 0, Hz * 2, R);
         Require (R.Status = 0);
         Clients (I) := R.Value;
         Control (1, 11 + I, 0, 0, Hz / 2, R);
         Require (R.Status = 0);
         Servers (I) := R.Value;
         Call (9, Clients (I), I * 2, Request, 1);
         Call (9, Clients (I), I * 2 + 1, Answer, 0);
         Call (9, Clients (I), 20, Gate_Page, 0);
         Call (9, Servers (I), I * 2, Request, 0);
         Call (9, Servers (I), I * 2 + 1, Answer, 1);
         Call (10, Clients (I), 0, Servers (I));
         Call (3, Servers (I), Clients (I));
         Store (Base (I) + 8, Servers (I));
      end loop;
      for I in Lane range 1 .. N - 1 loop
         Call (7, Clients (I), I, Hz * 2);
      end loop;
      for Mode in Phase loop
         Store (Start_Page, Mode);
         Dispatch;
         for I in Lane range 0 .. N - 1 loop
            Await (Base (I) + 16, Mode);
            Before (I) := Load (Stats + I * 128);
            Acquires (I) := Load (Stats + I * 128 + 8);
         end loop;
         T := Stamp;
         Store (Start_Page + 16, T + Hz / 1000);
         Store (Start_Page + 8, Mode);
         Dispatch;
         for I in Lane range 0 .. N - 1 loop
            Await (Base (I) + 24, Mode);
            V := Load (Stats + I * 128);
            Before (I) := V - Before (I);
            V := Load (Stats + I * 128 + 8);
            Acquires (I) := V - Acquires (I);
         end loop;
         for I in Lane range 0 .. N - 1 loop
            Header (408);
            Vsock.Transmit (Mode, 0);
            Vsock.Transmit (I, 0);
            Vsock.Transmit (Before (I), 0);
            Vsock.Transmit (Acquires (I), 0);
            for J in Word range 0 .. 403 loop
               V := Load (Base (I) + 32 + J * 8);
               Vsock.Transmit (V, Boolean'Pos (J = 403));
            end loop;
            Confirm;
         end loop;
      end loop;
      if N >= 2 then Wake_Test; end if;
   end Drive;
   Active : Word;
begin
   case Role is
      when 0 =>
         Active := Load (16#4010_3000#);
         if Active = 0 and CPUs >= 2 then
            Vsock.Init;
            Mapping_Test;
            return;
         end if;
         if Active not in 1 .. 10 or Active > CPUs or Grant /= Period then Fail; end if;
         Vsock.Init;
         Header (3);
         Vsock.Transmit (CPUs, 0);
         Vsock.Transmit (Active, 0);
         Vsock.Transmit (Hz, 1);
         Confirm;
         Accounting;
         Drive (Active);
      when 1 .. 10 => Client (Role - 1);
      when 11 .. 20 => Server;
      when 31 => Receiver;
      when 32 => Store (Request, 123);
      when 33 =>
         declare
            Id : constant Word := Load (Request + 8);
            R : Report;
         begin
            Call (4, Id, Hz);
            Control (23, Id, 0, 0, 0, R);
            Require (R.Status = 0 and R.Value /= Id);
            declare
               Next_Id : constant Word := R.Value;
            begin
               Control (4, Next_Id, Hz, 0, 0, R);
               Require (R.Status = 5);
            end;
            Pause_Turn;
         end;
      when Args =>
         declare
            Value : constant Word := Load (Args);
         begin
            Store (Request, Value);
            Pause_Turn;
         end;
      when others => Fail;
   end case;
end IPC_Trial;
