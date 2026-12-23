package body Virtio with SPARK_Mode is
   -- Modern VirtIO PCI, VZ direct boot. Bus mastering stays off until
   -- BAR assignment. Only the service root maps these device windows.
   procedure Discover (D : out Device) is
      PCI, Id, Ptr, Kind, Bar, Offset, Flags : Word;
      Assigned : array (Word range 0 .. 5) of Boolean := (others => False);
   begin
      D := (others => 0);
      for Slot in 0 .. 31 loop
         PCI := 16#4000_0000# + Word (Slot) * 16#8000#;
         Id := Read32 (PCI);
         if Id = 16#1053_1AF4# then
            Write16 (PCI + 4, 0);
            Ptr := Read8 (PCI + 16#34#);
            for Cap in 1 .. 48 loop
               exit when Ptr = 0;
               if Ptr < 64 or Ptr > 252 or Ptr mod 4 /= 0 then Fail; end if;
               Id := Read8 (PCI + Ptr);
               if Id = 9 then
                  Kind := Read8 (PCI + Ptr + 3);
                  if Kind in 1 .. 4 then
                     Bar := Read8 (PCI + Ptr + 4);
                     Offset := Read32 (PCI + Ptr + 8);
                     if Bar > 5 or Offset >= 16#40000# then Fail; end if;
                     declare
                        Addr : constant Word := 16#5000_0000# + Bar * 16#40000#;
                        Reg : constant Word := PCI + 16 + Bar * 4;
                     begin
                        if not Assigned (Bar) then
                           Flags := Read32 (Reg);
                           if Flags mod 2 /= 0 then Fail; end if;
                           Write32 (Reg, Addr);
                           if (Flags and 6) = 4 then Write32 (Reg + 4, 0); end if;
                           Assigned (Bar) := True;
                        end if;
                        case Kind is
                           when 1 => D.Common := Addr + Offset;
                           when 2 =>
                              D.Notify := Addr + Offset;
                              D.Multiplier := Read32 (PCI + Ptr + 16);
                           when 4 => D.Config := Addr + Offset;
                           when others => null;
                        end case;
                     end;
                  end if;
               end if;
               Ptr := Read8 (PCI + Ptr + 1);
            end loop;
            if D.Common = 0 or D.Notify = 0 or D.Config = 0 then Fail; end if;
            Write16 (PCI + 4, 6);
            Fence;
            return;
         end if;
      end loop;
      Fail;
   end Discover;

   procedure Address (Reg, Value : Word) is
   begin
      Write32 (Reg, Value);
      Write32 (Reg + 4, Value / 2 ** 32);
   end Address;

   procedure Setup (D : Device; N : Word; Q : out Queue) is
      C : constant Word := D.Common;
      Base : constant Word := DMA_Base + 4096 * N;
      Size, Door : Word;
   begin
      Write16 (C + 22, N);
      Size := Read16 (C + 24);
      if Size < 8 then Fail; end if;
      Write16 (C + 24, 8);
      Door := Read16 (C + 30);
      Q := (Base, D.Notify + D.Multiplier * Door,
            DMA_Base + 16384 + N * 16384, N, 0);
      -- One descriptor outstanding per queue. Suppress completion IRQs
      -- during this finite, synchronous exchange.
      Write16 (Base + 256, 1);
      Write16 (Base + 258, 0);
      Write16 (Base + 514, 0);
      Address (C + 32, Base);
      Address (C + 40, Base + 256);
      Address (C + 48, Base + 512);
      Fence;
      Write16 (C + 28, 1);
   end Setup;

   procedure Submit (Q : in out Queue; Bytes : Word) is
      A : constant Word := Q.Ring;
   begin
      if Bytes > 16384 then Fail; end if;
      Address (A, Q.Buffer);
      Write32 (A + 8, Bytes);
      Write32 (A + 12, (if Q.Number = 1 then 0 else 2));
      Write16 (A + 260 + 2 * (Q.Cursor mod 8), 0);
      Q.Cursor := (Q.Cursor + 1) mod 65536;
      Fence;
      Write16 (A + 258, Q.Cursor);
      Fence;
      Write16 (Q.Doorbell, Q.Number);
   end Submit;

   procedure Collect (Q : Queue; Bytes : out Word) is
      Used : constant Word := Q.Ring + 512;
      Entry_At : constant Word := Used + 4 + 8 * ((Q.Cursor + 7) mod 8);
      V : Word;
   begin
      for Attempt in 1 .. 100_000_000 loop
         V := Read16 (Used + 2);
         exit when V = Q.Cursor;
         if Attempt = 100_000_000 then Fail; end if;
      end loop;
      Fence;
      V := Read32 (Entry_At);
      if V /= 0 then Fail; end if;
      Bytes := Read32 (Entry_At + 4);
   end Collect;

   procedure Start (CID : out Word; Rx, Tx : out Queue) is
      D : Device;
      C, V, Hi : Word;
      Events : Queue;
   begin
      Discover (D);
      C := D.Common;
      Write8 (C + 20, 0);
      for Attempt in 1 .. 100_000 loop
         V := Read8 (C + 20);
         exit when V = 0;
         if Attempt = 100_000 then Fail; end if;
      end loop;
      Write8 (C + 20, 1);
      Write8 (C + 20, 3);
      Write32 (C, 1);
      V := Read32 (C + 4);
      if V mod 2 = 0 then Fail; end if;
      Write32 (C + 8, 0);
      Write32 (C + 12, 0);
      Write32 (C + 8, 1);
      Write32 (C + 12, 1); -- VIRTIO_F_VERSION_1
      Write8 (C + 20, 11);
      V := Read8 (C + 20);
      if (V and 8) = 0 then Fail; end if;
      CID := Read32 (D.Config);
      Hi := Read32 (D.Config + 4);
      CID := CID + Hi * 2 ** 32;
      Setup (D, 0, Rx);
      Setup (D, 1, Tx);
      Setup (D, 2, Events);
      Write8 (C + 20, 15);
      Submit (Events, 4);
      if Events.Cursor /= 1 then Fail; end if;
      Submit (Rx, 16384);
   end Start;
end Virtio;
