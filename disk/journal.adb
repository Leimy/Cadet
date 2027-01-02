package body Journal with SPARK_Mode is
   Magic : constant Word := 16#3145_4341_5053_4443#;  -- CDSPACE1
   function Base (Part : Area) return Word is (Word (Area'Pos (Part)) * 32)
     with Post => Base'Result = (if Part = Primary then 0 else 32);
   function Sector (Part : Area; Rev : Word) return Word is
     (Base (Part) + 8 + 8 * (Rev mod 2))
     with Post => Sector'Result in Base (Part) + 8 .. Base (Part) + 16;

   -- CRC-32C detects accidental damage. The device and its owner are trusted.
   function Checksum (P : Page) return Word is
      C : Word := 16#FFFF_FFFF#;
   begin
      for I in Page_Index loop
         for J in 0 .. 7 loop
            C := C xor (P (I) / 2**(J*8) mod 256);
            for K in 1 .. 8 loop
               C := C / 2 xor (if C mod 2 = 1 then 16#82F6_3B78# else 0);
            end loop;
         end loop;
      end loop;
      return C xor 16#FFFF_FFFF#;
   end Checksum;

   Tx : constant Word := Down_Out + IO_Offset;
   Rx : constant Word := Down_In + IO_Offset;

   procedure Issue (Ticket : in out Word; Op, LBA, Count : Word; Result : out Word) is
   begin
      Store (Tx+8, Op);
      Store (Tx+16, LBA);
      Store (Tx+24, Count);
      Ticket := Ticket + 1;
      Store (Tx, Ticket);
      Signal (0);
      Await (Rx, Ticket);
      Result := Load (Rx+8);
   end Issue;

   procedure Read_Page (Ticket : in out Word; LBA, Count : Word;
                        P : out Page; Result : out Word) is
   begin
      Issue (Ticket, Disk_Read, LBA, Count, Result);
      for I in Page_Index loop
         if Result = OK and Word (I) < Count*64 then
            P (I) := Load (Rx+32+8*Word (I));
         else
            P (I) := 0;
         end if;
      end loop;
   end Read_Page;

   procedure Write_Page (Ticket : in out Word; LBA, Count : Word;
                         P : Page; Result : out Word) is
   begin
      for I in Page_Index loop
         exit when Word (I) >= Count*64;
         Store (Tx+32+8*Word (I), P (I));
      end loop;
      Issue (Ticket, Disk_Write, LBA, Count, Result);
      if Result = OK then Issue (Ticket, Flush, 0, 0, Result); end if;
   end Write_Page;

   procedure Recover (Ticket : in out Word; P : out Page; Result : out Word;
                     Part : Area := Primary) is
      Rev, Sum : Word;
   begin
      Read_Page (Ticket, Base (Part), 1, P, Result);
      if Result /= OK then return; end if;
      if (for all I in 0 .. 63 => P (I) = 0) then
         -- Never reinitialize a volume with a lost commit selector.
         for I in 0 .. 1 loop
            Read_Page (Ticket, Sector (Part, Word (I)), 5, P, Result);
            if Result /= OK then return; end if;
            if (for some J in Page_Index => P (J) /= 0) then
               Result := Damaged;
               return;
            end if;
         end loop;
         return;
      end if;
      Rev := P (1);
      Sum := P (2);
      if P (0) /= Magic or Rev = 0 or P (3) /= not Rev or P (4) /= not Sum
        or (for some I in 5 .. 63 => P (I) /= Magic)
      then
         Result := Damaged;
         return;
      end if;
      Read_Page (Ticket, Sector (Part, Rev), 5, P, Result);
      if Result = OK and (P (0) /= Rev or Checksum (P) /= Sum) then
         Result := Damaged;
      end if;
   end Recover;

   procedure Commit (Ticket : in out Word; P : Page; Result : out Word;
                     Part : Area := Primary) is
      Buffer : Page;
   begin
      -- Before the area's selector changes, the previous committed slot remains
      -- authoritative even if the inactive slot is fully written.
      Write_Page (Ticket, Sector (Part, P (0)), 5, P, Result);
      if Result /= OK then return; end if;
      for I in Page_Index loop Buffer (I) := Magic; end loop;
      Buffer (1) := P (0);
      Buffer (2) := Checksum (P);
      Buffer (3) := not Buffer (1);
      Buffer (4) := not Buffer (2);
      Write_Page (Ticket, Base (Part), 1, Buffer, Result);
   end Commit;
end Journal;
