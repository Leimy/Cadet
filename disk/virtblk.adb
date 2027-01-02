package body Virtblk with SPARK_Mode is
   BAR : constant Word := 16#400C_0000#;
   Pool : constant Word := 16#400B_4000#;
   --  A fixed translation selected at link time, never supplied by callers.
   function IOVA return Word with Import, Convention => C,
     External_Name => "block_bus_address", Global => null;
   function Features return Word is (if IOVA = 16#20_0000# then 3 else 1);
   Avail : constant Word := Pool + 128;
   Used : constant Word := Pool + 160;
   Header : constant Word := Pool + 512;
   Status : constant Word := Pool + 528;
   Data : constant Word := Pool + 4096;

   function R8 (P : Word) return Word with Import, Convention => C,
     External_Name => "peek8", Volatile_Function, Global => (Input => Bus);
   function R16 (P : Word) return Word with Import, Convention => C,
     External_Name => "peek16", Volatile_Function, Global => (Input => Bus);
   function R32 (P : Word) return Word with Import, Convention => C,
     External_Name => "peek32", Volatile_Function, Global => (Input => Bus);
   procedure W8 (P, V : Word) with Import, Convention => C, Always_Terminates,
     External_Name => "poke8", Global => (In_Out => Bus);
   procedure W16 (P, V : Word) with Import, Convention => C, Always_Terminates,
     External_Name => "poke16", Global => (In_Out => Bus);
   procedure W32 (P, V : Word) with Import, Convention => C, Always_Terminates,
     External_Name => "poke32", Global => (In_Out => Bus);
   procedure W64 (P, V : Word) with Import, Convention => C, Always_Terminates,
     External_Name => "poke64", Global => (In_Out => Bus);
   procedure Fence with Import, Convention => C, Always_Terminates,
     External_Name => "barrier", Global => (In_Out => Bus);
   procedure Rearm with Import, Convention => C, Always_Terminates,
     External_Name => "cadet_rearm", Global => (In_Out => Bus);

   function Reset return Word is
      Status_Byte : Word;
   begin
      W8 (BAR + 20, 0);
      Fence;
      for I in 1 .. 100_000 loop
         Status_Byte := R8 (BAR + 20);
         if Status_Byte = 0 then
            Fence;
            return 1;
         end if;
      end loop;
      return 0;
   end Reset;

   procedure Start (Q : out Queue; Split : Boolean := False; Local : Boolean := False) is
      V, High : Word;
   begin
      Q := (False, Split, Local, 0, 0);
      W8 (BAR+20, 0);
      for I in 1 .. 1024 loop
         V := R8 (BAR+20);
         exit when V = 0;
         if I = 1024 then return; end if;
      end loop;
      W8 (BAR+20, 1);
      W8 (BAR+20, 3);
      W32 (BAR, 0);
      V := R32 (BAR+4);
      -- The optional third volume may be physically read-only. Other
      -- endpoints still require a writable device with explicit flush.
      if Local and IOVA = 16#7041_A000# and (V and 32) /= 0 then
         W32 (BAR+8, 0);
         W32 (BAR+12, 32);
      else
         if (V and 16#220#) /= 16#200# then return; end if;
         W32 (BAR+8, 0);
         W32 (BAR+12, 16#200#);
      end if;
      W32 (BAR, 1);
      V := R32 (BAR+4);
      if (V and Features) /= Features then return; end if;
      W32 (BAR+8, 1);
      W32 (BAR+12, Features);  -- ACCESS_PLATFORM only on the translated board
      W8 (BAR+20, 11);
      V := R8 (BAR+20);
      if V /= 11 then return; end if;
      V := R32 (BAR+16#2000#);
      High := R32 (BAR+16#2004#);
      if High /= 0 or V /= (if Split then 4096 else 2048) then return; end if;
      for I in 0 .. 1023 loop
         W64 (Pool + 8*Word (I), 0);
      end loop;
      if Local then W16 (Avail, 1); end if; -- NO_INTERRUPT
      W16 (BAR+22, 0);
      V := R16 (BAR+24);
      if V < 8 then return; end if;
      W16 (BAR+24, 8);
      W32 (BAR+32, IOVA); W32 (BAR+36, 0);
      W32 (BAR+40, IOVA + Avail - Pool); W32 (BAR+44, 0);
      W32 (BAR+48, IOVA + Used - Pool); W32 (BAR+52, 0);
      V := R16 (BAR+30);
      if V >= 1024 then return; end if;
      Q.Doorbell := BAR + 16#3000# + V*4;
      Fence;
      W16 (BAR+28, 1);
      W8 (BAR+20, 15);
      Fence;
      Q.Ready := True;
   end Start;

   procedure Descriptor (I, P, Size, Flags, Next : Word) is
      D : constant Word := Pool + 16*I;
   begin
      W64 (D, IOVA + P - Pool);
      W32 (D+8, Size);
      W16 (D+12, Flags);
      W16 (D+14, Next);
   end Descriptor;

   procedure Transfer (Q : in out Queue; Op, Sector, Count : Word;
                       Success : out Boolean; Lower : Boolean := False) is
      Size : constant Word := Count*512;
      Pos : constant Word := Used + 4 + (Q.Head mod 8)*8;
      V, Len, Id, Completion : Word;
   begin
      Success := False;
      if not Q.Ready then return; end if;
      if Op = Flush then
         if Sector /= 0 or Count /= 0 then return; end if;
      elsif Op not in Disk_Read .. Disk_Write or else Count not in 1 .. 5
        or else Sector > 2048 - Count
      then
         return;
      end if;
      W64 (Header, Op);
      -- A split device has two non-overlapping 1 MiB capabilities.
      -- The channel, never the client, selects the extent. FLUSH is global.
      W64 (Header+8, Sector + (if Q.Split and not Lower and Op /= Flush then 2048 else 0));
      W8 (Status, 255);
      Descriptor (0, Header, 16, 1, (if Op = Flush then 2 else 1));
      if Op /= Flush then
         if Op = Disk_Write then
            for I in Page_Index loop
               exit when Word (I)*8 >= Size;
               V := Load ((if Q.Local then Scratch elsif Lower then Down_In else Up_In) + IO_Offset + 32 + Word (I)*8);
               Store (Data + Word (I)*8, V);
            end loop;
         end if;
         Descriptor (1, Data, Size, (if Op = Disk_Read then 3 else 1), 2);
      end if;
      Descriptor (2, Status, 1, 2, 0);
      W16 (Avail + 4 + 2*(Q.Head mod 8), 0);
      Fence;
      Q.Head := (Q.Head + 1) mod 65_536;
      W16 (Avail+2, Q.Head);
      Fence;
      W16 (Q.Doorbell, 0);
      Fence;
      loop
         -- Clear INTx, arm the line, then recheck before sleeping.
         -- A wake from an IPC peer alone cannot complete this request.
         V := R8 (BAR+16#1000#);
         if (V and 2) /= 0 then Q.Ready := False; end if;
         if not Q.Local then Rearm; end if;
         Completion := R16 (Used+2);
         exit when Completion = Q.Head;
         if not Q.Local then Sleep; end if;
      end loop;
      Fence;
      Id := R32 (Pos);
      Len := R32 (Pos+4);
      V := R8 (Status);
      if not Q.Ready or Id /= 0 or V /= 0 or Len /= (if Op = Disk_Read then Size+1 else 1) then
         return;
      end if;
      if Op = Disk_Read then
         for I in Page_Index loop
            exit when Word (I)*8 >= Size;
            V := Load (Data + Word (I)*8);
            Store ((if Q.Local then Scratch elsif Lower then Down_Out else Up_Out) + IO_Offset + 32 + Word (I)*8, V);
         end loop;
      end if;
      Success := True;
   end Transfer;
end Virtblk;
