package body Datagrams with SPARK_Mode is
   function Valid_Length (Data : Frame; Size, Require_Sum : U32) return U32 is
      function Read_16 (I : Natural) return Natural is
        (Natural (Data (I)) * 256 + Natural (Data (I + 1)))
        with Pre => I < Data'Last, Post => Read_16'Result <= 65_535;

      Sum : Natural;
   begin
      if Size not in 16 .. 1488 then
         return 0;
      end if;
      if Read_16 (12) /= Natural (Size) - 8 or else Read_16 (8) = 0 then
         return 0;
      end if;
      if Read_16 (14) = 0 then
         return (if Require_Sum = 0 then Size - 8 else 0);
      end if;

      -- The address pair is already contiguous with the UDP segment.
      -- Add protocol and length to complete the IPv4 pseudo-header.
      Sum := 17 + Natural (Size) - 8;
      for I in 0 .. Natural (Size) / 2 - 1 loop
         pragma Loop_Invariant (Sum <= 1497 + I * 65_535);
         Sum := Sum + Read_16 (2 * I);
      end loop;
      if Size mod 2 = 1 then
         Sum := Sum + Natural (Data (Natural (Size) - 1)) * 256;
      end if;
      -- Fewer than 2**16 words. Two end-around carries suffice.
      for I in 1 .. 2 loop
         Sum := Sum mod 65_536 + Sum / 65_536;
      end loop;
      return (if Sum = 65_535 then Size - 8 else 0);
   end Valid_Length;
end Datagrams;
