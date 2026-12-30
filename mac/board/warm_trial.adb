with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
with Vsock;

-- Sole device owner in this profile. There are no active disk or NIC queues.
procedure Warm_Trial (Role, Hz, CPUs, Grant, Ticket : Word) with SPARK_Mode is
   Epoch : constant Word := Ticket / 65536;
   Sequence : constant Word := Epoch * 2 + 1;
   State : Vsock.Reset_State;
   R : Report;
   Request, Id, Seen : Word;

   function Select_Slot (Number, Current : Word; Released : Boolean) return Word
     is (if not Released or Current >= 16383 or Number / 256 /= Current
          or Number mod 256 > 4 then 0 else Number mod 256)
     with Post =>
       Select_Slot'Result <= 4 and
       (if Select_Slot'Result /= 0 then
           Released and Current < 16383 and Number / 256 = Current
           and Select_Slot'Result = Number mod 256);

   procedure Receive (Value : out Word) is
      B : Word;
   begin
      Value := 0;
      for J in Natural range 0 .. 7 loop
         B := Vsock.Octet;
         Value := Value or (B * 2 ** (8 * J));
      end loop;
   end Receive;

   procedure Check_Header (Number, Size : Word) is
      N, S : Word;
   begin
      Receive (N);
      Receive (S);
      Require (N = Number and S = Size);
   end Check_Header;
begin
   if Role = 60 then
      -- The trial has no device access in use. Exercise the actual
      -- user entry, stack, private data, clock and trap return path.
      Store (16#4010_7000#, Ticket);
      Seen := Load (16#4010_7000#);
      if Seen = Ticket and Ticket in 1 .. 2 and Hz > 0 and CPUs in 4 .. 16 then
         Call (2, 16#4B5#);
      end if;
      Fail;
   elsif Role > 0 then
      Seen := Core;
      Call (2, Seen);
      Fail;
   end if;
   if CPUs not in 4 .. 16 or Epoch > 16383 or Grant = 0 then Fail; end if;
   -- Every secondary must run a new actor and return its actual CPU.
   for I in Word range 1 .. CPUs - 1 loop
      Control (1, I, 0, 0, Hz, R);
      Require (R.Status = 0);
      Id := R.Value;
      Call (7, Id, I, Hz);
      loop
         Control (5, Id, 0, 0, 0, R);
         exit when R.Status /= 7;
      end loop;
      Require (R.Status = 0 and R.Value = I);
   end loop;
   Vsock.Open (Vsock.Local_Port'First + Epoch);
   Vsock.Transmit (Sequence, 0);
   Vsock.Transmit (3, 0);
   Vsock.Transmit (Ticket, 0);
   Vsock.Transmit (CPUs, 0);
   Seen := Stamp;
   Vsock.Transmit (Seen, 1);
   Check_Header (Sequence, 0);
   Vsock.Transmit (Sequence + 1, 0);
   Vsock.Transmit (0, 1);
   loop
      Seen := Vsock.Arm_Input;
      exit when Seen /= 0;
      Call (14, 0);
   end loop;
   Check_Header (Sequence + 1, 8);
   Receive (Request);
   Vsock.Begin_Reset (State);
   Vsock.Poll_Reset (State, 100_000);
   Call (2, Select_Slot (Request, Epoch, Vsock.Released (State)));
   Fail;
end Warm_Trial;
