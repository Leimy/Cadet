package body Images with SPARK_Mode is
   procedure Decode (File : Buffer; Size : Word; Staging : out Buffer; PC : out Word) is
      function Get (Offset, Width : Natural) return Word
        with Pre => Width in 1 .. 8 and Offset <= 176 - Width
      is
         V : Word := 0;
      begin
         for J in reverse Offset .. Offset + Width - 1 loop
            V := V * 256 + Word (File (J));
         end loop;
         return V;
      end Get;
      --  ELF64 little-endian AArch64 ET_EXEC. Require exactly one text
      --  segment and one data segment, no interpreter or relocation.
      function Segment (H : Natural; Flags, Base : Word) return Boolean
        with Pre => H = 64 or H = 120
      is
         Offset : constant Word := Get (H + 8, 8);
         Count : constant Word := Get (H + 32, 8);
         Memory : constant Word := Get (H + 40, 8);
      begin
         return Get (H, 4) = 1 and Get (H + 4, 4) = Flags
           and Get (H + 16, 8) = Base and Get (H + 48, 8) = 4096
           and Offset mod 4096 = 0 and Offset in 4096 .. Size
           and Count <= Size - Offset and Count <= Memory and Memory <= 32768;
      end Segment;
      Code : constant Word := 16#400A_1000#;
      Start, Offset, Count : Word;
   begin
      PC := 0;
      Staging := (others => 0);
      if Size not in 176 .. 65536 or else Get (0, 4) /= 16#464C_457F#
        or else Get (4, 2) /= 258 or else Get (6, 1) /= 1
        or else Get (16, 2) /= 2 or else Get (18, 2) /= 183
        or else Get (20, 4) /= 1 or else Get (32, 8) /= 64
        or else Get (52, 2) /= 64 or else Get (54, 2) /= 56 or else Get (56, 2) /= 2
        or else not Segment (64, 5, Code) or else not Segment (120, 6, 16#4010_0000#)
      then return; end if;
      Start := Get (24, 8);
      Count := Get (96, 8);
      if Count not in 4 .. 32768 or else Start mod 4 /= 0
        or else Start not in Code .. Code + Count - 4
        or else Get (72, 8) + Count > Get (128, 8)
      then return; end if;
      for I in 0 .. 1 loop
         Offset := Get (72 + I * 56, 8);
         Count := Get (96 + I * 56, 8);
         if Count > 32768 or Offset > 65536 - Count then return; end if;
         for J in 0 .. Integer (Count) - 1 loop
            Staging (I * 32768 + J) := File (Integer (Offset) + J);
         end loop;
      end loop;
      PC := Start;
   end Decode;
end Images;
