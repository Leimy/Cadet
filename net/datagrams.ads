package Datagrams with Pure, SPARK_Mode is
   type Byte is mod 2 ** 8 with Size => 8;
   type Frame is array (0 .. 1513) of Byte with Convention => C;
   type U32 is mod 2 ** 32 with Size => 32;

   -- Eight IPv4 address bytes followed by UDP. The caller supplies a
   -- private Message.bytes and initializes its first Size bytes. A zero
   -- result means discard. A successful length includes the UDP header.
   function Valid_Length (Data : Frame; Size, Require_Sum : U32) return U32
     with Global => null, Export, Convention => C, External_Name => "udp_length",
          Post => (if Valid_Length'Result /= 0 then
             Size in 16 .. 1488 and then Valid_Length'Result in 8 .. 1480
             and then Valid_Length'Result = Size - 8
             and then Valid_Length'Result = U32 (Data (12)) * 256 + U32 (Data (13))
             and then (Data (8) /= 0 or Data (9) /= 0)
             and then (Require_Sum = 0 or Data (14) /= 0 or Data (15) /= 0));
end Datagrams;
