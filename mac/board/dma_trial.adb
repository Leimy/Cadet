with Console_Window; use Console_Window;
with Desktop_Ports; use Desktop_Ports;
with Pages; use Pages;
with Vsock;

--  Alternative EL0 initial program for disposable VZ boots only. Same
--  board setup, trap path and serial driver as the packaged desktop.
procedure DMA_Trial (Role, Hz, CPUs, Grant, Period : Word) with SPARK_Mode is
   RX : constant := Pool + 16#3000#;
   Fault : constant := 5;
   Denied : constant := 1;
   Late : constant := 16#1122_3344_5566_7788#;
   Fresh : constant := 16#AABB_CCDD_EEFF_9911#;
   function Half (A : Word) return Word with Import, Convention => C,
     External_Name => "read_half", Volatile_Function, Global => (Input => Environment),
     Pre => A in Pool + 258 | Pool + 514;
   function Read (A : Word) return Word with Import, Convention => C,
     External_Name => "read_word", Volatile_Function, Global => (Input => Environment),
     Pre => A = Base + 4 or (A in Pool .. Limit - 4 and A mod 4 = 0);
   procedure Fence with Import, Convention => C, External_Name => "barrier",
     Global => (In_Out => Environment), Always_Terminates;
   procedure Check (OK : Boolean) is
   begin
      if not OK then Fail; end if;
   end Check;
   procedure Create (Generation : Word; Id : out Word) is
      Result : Report;
   begin
      Id := 0;
      Control (1, Generation, 2, 0, Hz / 4, Result);
      Check (Result.Status = 0);
      Id := Result.Value;
   end Create;
   procedure Check_Late is
      Lo, Hi : Word;
   begin
      Lo := Read (RX + 44);
      Hi := Read (RX + 48);
      Check (Lo = Late mod 2 ** 32 and Hi = Late / 2 ** 32);
   end Check_Late;
   R : Report;
   State : Vsock.Reset_State;
   Old, Replacement, V, Start_Time, Now : Word;
begin
   if Role = 1 then
      Vsock.Init;
      -- Init leaves bank 1 selected. Bit 1 is VIRTIO_F_ACCESS_PLATFORM.
      V := Read (Base + 4);
      Vsock.Transmit (V, 0);
      Vsock.Transmit (16#A11C_E001#, 1);
      Fail; -- intentional EL0 fault with a writable RX descriptor posted
   elsif Role = 2 then
      Vsock.Open (49153);
      Vsock.Transmit (16#A11C_E002#, 1);
      for I in 0 .. 7 loop
         V := Vsock.Octet;
         Check (V = (Fresh / 2 ** (8 * I)) mod 256);
      end loop;
      Vsock.Transmit (Vsock.Stale_Packets, 0);
      Vsock.Transmit (Fresh, 1);
      Pause_Turn;
      Fail;
   end if;

   Check (Role = 0 and CPUs = 4 and Grant = Hz and Period = Hz);
   Create (1, Old);
   Control (4, Old, Hz / 4, 0, 0, R);
   Check (R.Status = Fault);
   Control (5, Old, 0, 0, 0, R);
   Check (R.Status = Fault);
   Control (4, Old, 1, 0, 0, R);
   Check (R.Status = Denied);

   --  Demand evidence *after* collection that the posted descriptor
   --  has not completed. An early host response cannot pass this test.
   V := Half (Pool + 258);
   Check (V = 2);
   V := Half (Pool + 514);
   Check (V = 1);
   Start_Time := Stamp;
   loop
      V := Half (Pool + 514);
      exit when V = 2;
      Now := Stamp;
      Check (V = 1 and Now - Start_Time < Hz * 2);
   end loop;
   Fence;
   V := Read (Pool + 524);
   Check (V = 0);
   V := Read (Pool + 528);
   Check (V = 52);
   Check_Late;

   Vsock.Begin_Reset (State);
   Vsock.Poll_Reset (State, 0);
   Check (not Vsock.Released (State));
   Check_Late;
   Vsock.Poll_Reset (State, 100_000);
   if not Vsock.Released (State) then Fail; end if;
   for I in Word range 0 .. Bytes / 4 - 1 loop
      V := Read (Pool + 4 * I);
      Check (V = 0);
   end loop;
   Create (2, Replacement);
   Check (Replacement /= Old);
   Control (4, Old, 1, 0, 0, R);
   Check (R.Status = Denied);
   Control (4, Replacement, Hz / 4, 0, 0, R);
   Check (R.Status = 6);
   --  Keep the guest alive until the host has checked the final reply.
   loop
      Control (14, 0, 0, 0, 0, R);
   end loop;
end DMA_Trial;
