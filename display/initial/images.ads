with Pages; use Pages;
package Images with SPARK_Mode is
   type Byte is mod 2 ** 8;
   type Buffer is array (0 .. 65535) of Byte;
   --  Two disjoint fixed-size windows. The first is RX after sealing.
   procedure Decode (File : Buffer; Size : Word; Staging : out Buffer; PC : out Word)
     with Global => null, Post => PC = 0 or else
       (PC in 16#400A_1000# .. 16#400A_8FFC# and then PC mod 4 = 0);
end Images;
