with Web_Packets; use Web_Packets;
with Web_Channels; use Web_Channels;

--  Apple VZ modern virtio-net. RX owns four buffers. Lend one to TX only
--  after RX completion and return it only after the TX completion.
procedure Web_NIC (Startup : Word) with SPARK_Mode is
   pragma Unreferenced (Startup);
   Pool : constant Word := 16#400B_4000#;
   DMA  : constant Word := 16#7040_0000#;
   BAR  : constant Word := 16#400C_0000#;
   Status : constant Word := 16#400C_4000#;
   subtype Ring is Word range 0 .. 1;
   subtype Buffer is Word range 0 .. 3;
   subtype Door is Word range 0 .. 4092;
   type Pair is array (Ring) of Door;
   Bell : Pair := (others => 0);
   Avail, Used : array (Ring) of Word := (others => 0);
   function R8 (A : Word) return Word with Import, Convention => C, External_Name => "read_byte",
     Volatile_Function, Global => (Input => Environment);
   function R16 (A : Word) return Word with Import, Convention => C, External_Name => "read_half",
     Volatile_Function, Global => (Input => Environment);
   function R32 (A : Word) return Word with Import, Convention => C, External_Name => "read_word",
     Volatile_Function, Global => (Input => Environment);
   procedure W8 (A, V : Word) with Import, Convention => C, External_Name => "write_byte",
     Global => (In_Out => Environment), Always_Terminates;
   procedure W16 (A, V : Word) with Import, Convention => C, External_Name => "write_half",
     Global => (In_Out => Environment), Always_Terminates;
   procedure W32 (A, V : Word) with Import, Convention => C, External_Name => "write_word",
     Global => (In_Out => Environment), Always_Terminates;
   procedure W64 (A, V : Word) with Import, Convention => C, External_Name => "write_double",
     Global => (In_Out => Environment), Always_Terminates;
   procedure Store (A, V : Word) with Import, Convention => C, External_Name => "release_word",
     Global => (In_Out => Environment), Always_Terminates;
   procedure Fence with Import, Convention => C, External_Name => "barrier",
     Global => (In_Out => Environment), Always_Terminates;
   procedure Wait with Import, Convention => C, External_Name => "cadet_wait",
     Global => (In_Out => Environment), Always_Terminates => False;
   procedure Arm with Import, Convention => C, External_Name => "cadet_rearm",
     Global => (In_Out => Environment), Always_Terminates;
   procedure Stop (Reason : Word) with Import, Convention => C, External_Name => "cadet_reply",
     Global => (In_Out => Environment), No_Return;

   function Data (Id : Buffer) return Word is (8192 + 4096 * Id)
     with Post => Data'Result in 8192 .. 32768 - 2048;
   function Base (Q : Ring) return Word is (Pool + Q * 4096);

   procedure Configure is
      X : Word;
      MAC : constant array (Word range 0 .. 5) of Word := (82, 84, 0, 202, 222, 1);
   begin
      W8 (BAR + 20, 0);
      loop X := R8 (BAR + 20); exit when X = 0; end loop;
      W8 (BAR + 20, 1);
      W8 (BAR + 20, 3);
      W32 (BAR, 0);
      X := R32 (BAR + 4);
      if (X and 40) /= 40 then Stop (6); end if;
      W32 (BAR + 8, 0);
      W32 (BAR + 12, 40);
      W32 (BAR, 1);
      X := R32 (BAR + 4);
      if (X and 3) /= 1 then Stop (7); end if;
      W32 (BAR + 8, 1);
      W32 (BAR + 12, 1);
      W8 (BAR + 20, 11);
      X := R8 (BAR + 20);
      if X /= 11 then Stop (8); end if;
      for I in MAC'Range loop
         X := R8 (BAR + 8192 + I);
         if X /= MAC (I) then Stop (9); end if;
      end loop;
      X := R16 (BAR + 8202);
      if X < 1500 then Stop (10); end if;
      for I in Word range 0 .. 4095 loop W64 (Pool + 8 * I, 0); end loop;
      for Q in Ring loop
         W16 (BAR + 22, Q);
         X := R16 (BAR + 24);
         if X < 8 then Stop (11); end if;
         W16 (BAR + 24, 8);
         W64 (BAR + 32, DMA + Q * 4096);
         W64 (BAR + 40, DMA + Q * 4096 + 128);
         W64 (BAR + 48, DMA + Q * 4096 + 152);
         X := R16 (BAR + 30);
         if X > 1023 then Stop (12); end if;
         Bell (Q) := 4 * X;
         Fence;
         W16 (BAR + 28, 1);
      end loop;
   end Configure;

   procedure Post (Q : Ring; Id : Buffer; Length : Word)
     with Pre => Length in 1 .. 2048
   is
      Descriptor : constant Word := (if Q = 0 then Id else 0);
      D : constant Word := Base (Q) + 16 * Descriptor;
      Addr : constant Word := DMA + Data (Id);
   begin
      pragma Assert (Addr >= DMA and Addr + Length <= DMA + 32768);
      W64 (D, Addr);
      W32 (D + 8, Length);
      W16 (D + 12, (if Q = 0 then 2 else 0));
      W16 (Base (Q) + 132 + 2 * (Avail (Q) mod 8), Descriptor);
      Fence;
      Avail (Q) := (Avail (Q) + 1) mod 65536;
      W16 (Base (Q) + 130, Avail (Q));
      Fence;
   end Post;

   procedure Kick (Q : Ring) is
   begin
      W16 (BAR + 12288 + Bell (Q), Q);
      Fence;
   end Kick;

   procedure Collect (Q : Ring; Id, Length : out Word) is
      Entry_At : constant Word := Base (Q) + 156 + 8 * (Used (Q) mod 8);
      V : Word;
   begin
      loop
         V := R8 (BAR + 4096);
         Fence;
         Arm;
         V := R16 (Base (Q) + 154);
         exit when V /= Used (Q);
         Wait;
      end loop;
      Fence;
      Id := R32 (Entry_At);
      Length := R32 (Entry_At + 4);
      Used (Q) := (Used (Q) + 1) mod 65536;
   end Collect;

   Seq : Word := 0;
   Id, N, Tag, Len, V, A : Word;
   P : Packet := Empty;
begin
   Configure;
   for I in Buffer loop Post (0, I, 2048); end loop;
   W8 (BAR + 20, 15);
   Kick (0);
   Store (Status, 1);
   loop
      Collect (0, Id, N);
      if Id not in Buffer or N not in 12 .. 2048 then Stop (13); end if;
      A := Pool + Data (Id);
      P.N := (if N <= 1526 then Size (N - 12) else 0);
      for J in 0 .. P.N - 1 loop
         V := R8 (A + 12 + Word (J));
         P.B (J) := Byte (V mod 256);
      end loop;
      Store (Status + 16, Seq + 1);
      Ask (Seq, P);
      if P.N >= 60 then
         for J in Word range 0 .. 11 loop W8 (A + J, 0); end loop;
         for J in 0 .. P.N - 1 loop W8 (A + 12 + Word (J), Word (P.B (J))); end loop;
         Post (1, Id, 12 + Word (P.N));
         Kick (1);
         Collect (1, Tag, Len);
         if Tag /= 0 then Stop (14); end if;
      end if;
      Post (0, Id, 2048);
      Kick (0);
      Store (Status + 8, Seq);
   end loop;
end Web_NIC;
