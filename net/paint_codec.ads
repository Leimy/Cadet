--  Private paint wire format. Both actors see only their own buffers.
package Paint_Codec with SPARK_Mode, Pure is
   type Word is mod 2 ** 64 with Size => 64;
   type Block is array (1 .. 1280) of Character with Convention => C;
   --  Zero means use the ordinary literal/run encoding instead.
   procedure Pack (Pixels : Block; Data : out Block; Length : out Word)
     with Global => null, Export, Convention => C, External_Name => "paint_pack",
          Post => Length <= Block'Length;
   procedure Unpack (Data : Block; Length : Word; Pixels : out Block; Valid : out Word)
     with Global => null, Export, Convention => C, External_Name => "paint_unpack",
          Post => Valid <= 1;
end Paint_Codec;
