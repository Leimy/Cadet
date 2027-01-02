with Channels; use Channels;
package Virtblk with SPARK_Mode is
   type Queue is record
      Ready, Split, Local : Boolean;
      Head : Word range 0 .. 65_535;
      Doorbell : Word;
   end record;
   function Reset return Word with Side_Effects, Global => (In_Out => Bus),
     Export, Convention => C, External_Name => "block_reset",
     Post => Reset'Result <= 1;
   procedure Start (Q : out Queue; Split : Boolean := False; Local : Boolean := False) with Global => (In_Out => Bus);
   --  The resident application lends one private staging page when
   --  it owns the device directly. No peer can map this scratch area.
   Scratch : constant Word := 16#4010_0000#;
   procedure Transfer (Q : in out Queue; Op, Sector, Count : Word;
                       Success : out Boolean; Lower : Boolean := False) with Global => (In_Out => Bus);
end Virtblk;
