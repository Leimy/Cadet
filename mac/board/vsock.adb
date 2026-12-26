with Console_Window; use Console_Window;
with Desktop_Ports; use Desktop_Ports;
package body Vsock with SPARK_Mode is
   --  Split rings, three queues of depth eight, one outstanding descriptor
   --  per queue. The device never supplies an address or a descriptor index.
   subtype Queue is Word range 0 .. 2;
   Input : constant Queue := 0;
   Output : constant Queue := 1;
   Events : constant Queue := 2;
   RX : constant := Pool + 16#3000#;
   TX : constant := Pool + 16#7000#;
   Event_Buffer : constant := Pool + 16#2800#;
   Header : constant := 44;
   Max_RX : constant := 16384;
   Max_TX : constant := 3808;
   subtype Payload is Word range 0 .. Max_TX;
   subtype Cursor is Word range Header .. Max_RX;
   subtype Door_Index is Word range 0 .. 1023;
   type Doors is array (Queue) of Door_Index;
   type Heads is array (Queue) of Word range 0 .. 65535;
   Door : Doors := (others => 0);
   Head : Heads := (others => 0);
   Next, Stop : Cursor := Header;
   Buffered : Payload := 0;
   CID : Word := 0;
   Source : Local_Port := Local_Port'First;
   Discarded : Word := 0;

   function Stale_Packets return Word is (Discarded);
   --  Credit counters wrap modulo 2**32 independently of buffer offsets.
   Mask : constant := 16#FFFF_FFFF#;
   Received, Sent, Window, Forwarded : Word := 0;

   function Ring (Q : Queue) return Word is (Pool + 4096 * Q);
   function Inside (A, N : Word) return Boolean is
     (N in 1 .. Bytes and then A in Physical .. Physical + Bytes - N);

   --  The preconditions on the assembly boundary are obligations on
   --  *every caller*. Reads, including lengths and offsets, are arbitrary.
   function Access_OK (A, Width : Word) return Boolean is
     (Width in 1 | 2 | 4 | 8 and then A in Base .. Limit - Width
      and then A mod Width = 0);
   function R8 (A : Word) return Word with Import, Convention => C,
     External_Name => "read_byte", Volatile_Function, Global => (Input => Environment),
     Pre => Access_OK (A, 1) and then
       (A in Base + 20 | Base + 4096 | RX + Header .. TX - 1);
   function R16 (A : Word) return Word with Import, Convention => C,
     External_Name => "read_half", Volatile_Function, Global => (Input => Environment),
     Pre => Access_OK (A, 2);
   function R32 (A : Word) return Word with Import, Convention => C,
     External_Name => "read_word", Volatile_Function, Global => (Input => Environment),
     Pre => Access_OK (A, 4);
   function R64 (A : Word) return Word with Import, Convention => C,
     External_Name => "read_double", Volatile_Function, Global => (Input => Environment),
     Pre => Access_OK (A, 8);

   --  Only register writes of the indicated widths are admitted. The
   --  high halves of all queue bases are zero. Include both event fields
   --  in the conservative sizes for the available and used rings.
   procedure W8 (A, V : Word) with Import, Convention => C, External_Name => "write_byte",
     Global => (In_Out => Environment), Always_Terminates,
     Pre => Access_OK (A, 1) and then (A = Base + 20 or A in TX + Header .. TX + Header + Max_TX - 1);
   procedure W16 (A, V : Word) with Import, Convention => C, External_Name => "write_half",
     Global => (In_Out => Environment), Always_Terminates,
     Pre => Access_OK (A, 2) and then
       (A in TX + 28 | TX + 30 or else
        (A in Pool .. Pool + 3 * 4096 - 1 and then
           ((A - Pool) mod 4096 in 256 .. 258 or else
             ((A - Pool) mod 4096 in 260 .. 274 and V = 0))) or else
        (A in Base + 8192 .. Base + 12286 and V in Queue) or else
        (A = Base + 22 and V in Queue) or else (A = Base + 24 and V = 8) or else
        (A = Base + 28 and V = 1));
   procedure W32 (A, V : Word) with Import, Convention => C, External_Name => "write_word",
     Global => (In_Out => Environment), Always_Terminates,
     Pre => Access_OK (A, 4) and then
       (A in TX + 16 | TX + 20 | TX + 24 | TX + 36 | TX + 40 or else
        (A = Ring (Input) + 8 and V = Max_RX) or else
        (A = Ring (Output) + 8 and V in Header .. Header + Max_TX) or else
        (A = Ring (Events) + 8 and V = 4) or else
        (A in Ring (Input) + 12 | Ring (Events) + 12 and V = 2) or else
        (A = Ring (Output) + 12 and V = 0) or else
        (A = Base and V = 1) or else
        (A in Base + 8 | Base + 12 and V in 0 .. 1) or else
        (A = Base + 32 and then Inside (V, 128)) or else
        (A = Base + 40 and then Inside (V, 22)) or else
        (A = Base + 48 and then Inside (V, 70)) or else
        (A in Base + 36 | Base + 44 | Base + 52 and V = 0));
   procedure W64 (A, V : Word) with Import, Convention => C, External_Name => "write_double",
     Global => (In_Out => Environment), Always_Terminates,
     Pre => Access_OK (A, 8) and then
       (A in TX | TX + 8 or else
        (A = Ring (Input) and V = Physical + (RX - Pool)) or else
        (A = Ring (Output) and V = Physical + (TX - Pool)) or else
        (A = Ring (Events) and V = Physical + (Event_Buffer - Pool)));
   procedure Clear (A, V : Word) with Import, Convention => C, External_Name => "write_double",
     Global => (In_Out => Environment), Always_Terminates,
     Pre => Access_OK (A, 8) and then A >= Pool and then V = 0;
   procedure Fence with Import, Convention => C, External_Name => "barrier",
     Global => (In_Out => Environment), Always_Terminates;

   --  The only nonzero descriptor writer. No chaining, indirect tables
   --  or addresses from a packet. Each entire span fits its own slot.
   procedure Describe (Q : Queue; Bus, N : Word) with
     Pre => Inside (Bus, N) and then
       (case Q is
          when Input => Bus = Physical + (RX - Pool) and N = Max_RX,
          when Output => Bus = Physical + (TX - Pool) and N in Header .. Header + Max_TX,
          when Events => Bus = Physical + (Event_Buffer - Pool) and N = 4);
   procedure Describe (Q : Queue; Bus, N : Word) is
   begin
      W64 (Ring (Q), Bus);
      W32 (Ring (Q) + 8, N);
      W32 (Ring (Q) + 12, (if Q = Output then 0 else 2));
   end Describe;

   procedure Post (Q : Queue; Size : Payload := 0) is
      R : constant Word := Ring (Q);
   begin
      case Q is
         when Input  => Describe (Q, Physical + (RX - Pool), Max_RX);
         when Output => Describe (Q, Physical + (TX - Pool), Header + Size);
         when Events => Describe (Q, Physical + (Event_Buffer - Pool), 4);
      end case;
      W16 (R + 260 + 2 * (Head (Q) mod 8), 0);
      Fence;
      Head (Q) := (Head (Q) + 1) mod 65536;
      W16 (R + 258, Head (Q));
      Fence;
      W16 (Base + 8192 + 4 * Door (Q), Q);
      Fence;
   end Post;

   function Ready (Q : Queue) return Boolean with Volatile_Function;
   function Ready (Q : Queue) return Boolean is
      Used : constant Word := R16 (Ring (Q) + 514);
   begin
      return Used = Head (Q);
   end Ready;

   procedure Collect (Q : Queue; N : out Word) is
      P : constant Word := Ring (Q) + 516 + 8 * ((Head (Q) + 7) mod 8);
      Id : Word;
      IRQ : Word;
      R : Report;
      pragma Unreferenced (IRQ);
      Done : Boolean;
   begin
      loop
         Done := Ready (Q);
         exit when Done;
         if Q /= Output then
            --  Clear the level interrupt before the last empty check.
            IRQ := R8 (Base + 4096);
            Fence;
            Done := Ready (Q);
            if not Done then Control (14, 0, 0, 0, 0, R); end if;
         end if;
      end loop;
      Fence;
      Id := R32 (P);
      N := R32 (P + 4);
      if Id /= 0 then Fail; end if;
   end Collect;

   procedure Send (Op : Word; Size : Payload := 0) is
      Ignored : Word;
   begin
      W32 (TX + 24, Size);
      W16 (TX + 30, Op);
      W32 (TX + 40, Received);
      Post (Output, Size);
      Collect (Output, Ignored);
   end Send;

   procedure Receive (Opening : Boolean := False) is
      N, V, Op : Word;
   begin
      loop
         Collect (Input, N);
         if N not in Header .. Max_RX then Fail; end if;
         V := R64 (RX);
         if V /= 2 then Fail; end if;
         V := R64 (RX + 8);
         if V /= CID then Fail; end if;
         V := R32 (RX + 16);
         if V /= 9004 then Fail; end if;
         V := R32 (RX + 20);
         exit when V = Source;
         --  Reset retires queue ownership. The host can still have an old
         --  stream. Discard its packets before touching credit or cursors.
         if V not in Local_Port or V > Source then Fail; end if;
         Discarded := Discarded + 1;
         Post (Input);
      end loop;
      V := R16 (RX + 28);
      if V /= 1 then Fail; end if;
      V := R32 (RX + 24);
      if V /= N - Header then Fail; end if;
      Op := R16 (RX + 30);
      if (Op = 2) /= Opening then Fail; end if;
      Window := R32 (RX + 36);
      Forwarded := R32 (RX + 40);
      if Op = 5 and N > Header then
         Next := Header;
         Stop := N;
      else
         if N /= Header or Op not in 2 | 6 | 7 then Fail; end if;
         Post (Input);
         if Op = 7 then Send (6); end if;
      end if;
   end Receive;

   procedure Configure (Q : Queue) is
      R : constant Word := Physical + 4096 * Q;
      V : Word;
   begin
      W16 (Base + 22, Q);
      V := R16 (Base + 24);
      if V < 8 then Fail; end if;
      W16 (Base + 24, 8);
      V := R16 (Base + 30);
      if V not in Door_Index then Fail; end if;
      Door (Q) := V;
      Head (Q) := 0;
      W16 (Ring (Q) + 256, Boolean'Pos (Q = Output));
      W32 (Base + 32, R);       W32 (Base + 36, 0);
      W32 (Base + 40, R + 256); W32 (Base + 44, 0);
      W32 (Base + 48, R + 512); W32 (Base + 52, 0);
      Fence;
      W16 (Base + 28, 1);
   end Configure;

   procedure Begin_Reset (State : out Reset_State) is
   begin
      W8 (Base + 20, 0);
      Fence;
      State := Waiting;
   end Begin_Reset;

   procedure Scrub (Status : Word) with Pre => Status = 0;
   procedure Scrub (Status : Word) is
   begin
      --  VirtIO guarantees no further access to the old queues after
      --  status reads zero. Order that observation before any CPU store.
      Fence;
      for I in Word range 0 .. Bytes / 8 - 1 loop
         Clear (Pool + 8 * I, 0);
      end loop;
      Fence;
   end Scrub;

   procedure Poll_Reset (State : in out Reset_State; Limit : Natural) is
      Status : Word;
   begin
      if State /= Waiting then return; end if;
      for Poll in 1 .. Limit loop
         Status := R8 (Base + 20);
         if Status = 0 then
            Scrub (Status);
            State := Scrubbed;
            return;
         end if;
      end loop;
      --  Timeout leaves the entire pool quarantined. No queue is enabled.
   end Poll_Reset;

   procedure Open (Port : Local_Port) is
      State : Reset_State;
      V, Low : Word;
   begin
      Source := Port;
      Discarded := 0;
      Begin_Reset (State);
      Poll_Reset (State, 100_000);
      if not Released (State) then Fail; end if;
      Next := Header; Stop := Header; Buffered := 0;
      Sent := 0; Received := 0;
      W8 (Base + 20, 1);
      W8 (Base + 20, 3);
      W32 (Base, 1);
      V := R32 (Base + 4);
      if (V and 1) = 0 then Fail; end if;
      W32 (Base + 8, 0); W32 (Base + 12, 0);
      W32 (Base + 8, 1); W32 (Base + 12, 1);
      W8 (Base + 20, 11);
      V := R8 (Base + 20);
      if V /= 11 then Fail; end if;
      Low := R32 (Base + 12288);
      V := R32 (Base + 12292);
      CID := Low or V * 2 ** 32;
      for Q in Queue loop Configure (Q); end loop;
      W8 (Base + 20, 15);
      Post (Events);
      Post (Input);
      W64 (TX, CID); W64 (TX + 8, 2);
      W32 (TX + 16, Source); W32 (TX + 20, 9004);
      W16 (TX + 28, 1); W32 (TX + 36, Max_RX - Header);
      Send (1);
      Receive (Opening => True);
   end Open;

   procedure Init is
   begin
      Open (Local_Port'First);
   end Init;

   function Readable return Word is (Boolean'Pos (Next < Stop));

   function Arm_Input return Word is
      Done : Boolean;
   begin
      if Next < Stop then return 1; end if;
      Done := Ready (Input);
      return Boolean'Pos (Done);
   end Arm_Input;

   function Octet return Word is
      V : Word;
   begin
      while Next >= Stop loop Receive; end loop;
      V := R8 (RX + Next);
      Next := Next + 1;
      if Next = Stop then
         Received := (Received + Stop - Header) and Mask;
         Post (Input);
         Send (6);
      end if;
      return V;
   end Octet;

   function Room return Boolean is
      Used : constant Word := (Sent - Forwarded) and Mask;
   begin
      return Used <= Window and then Buffered <= Window - Used;
   end Room;

   procedure Transmit (V, Last : Word) is
   begin
      if Buffered > Max_TX - 8 then Fail; end if;
      for I in Word range 0 .. 7 loop
         W8 (TX + Header + Buffered + I, (V / 2 ** Natural (8 * I)) and 255);
      end loop;
      Buffered := Buffered + 8;
      if Last = 0 then return; end if;
      if not Room then
         Send (7);
         while not Room loop
            if Next /= Stop then Fail; end if;
            Receive;
         end loop;
      end if;
      Send (5, Buffered);
      Sent := (Sent + Buffered) and Mask;
      Buffered := 0;
   end Transmit;
end Vsock;
