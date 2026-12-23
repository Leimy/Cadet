with Channels; use Channels;
package Virtblk with SPARK_Mode is
   type Queue is record
      Ready : Boolean;
      Head : Word range 0 .. 65_535;
      Doorbell : Word;
   end record;
   procedure Start (Q : out Queue) with Global => (In_Out => Bus);
   procedure Transfer (Q : in out Queue; Op, Sector, Count : Word;
                       Success : out Boolean) with Global => (In_Out => Bus);
end Virtblk;
