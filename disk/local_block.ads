with Channels; use Channels;
package Local_Block with SPARK_Mode is
   function Transfer (Op, Sector, Count : Word) return Word
     with Export, Convention => C, External_Name => "local_sectors",
          Side_Effects, Post => Transfer'Result in 0 .. 1;
end Local_Block;
