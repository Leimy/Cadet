with Registers; use Registers;
package Virtio with SPARK_Mode is
   type Device is record
      Common, Notify, Multiplier, Config : Word;
   end record;
   type Queue is record
      Ring, Doorbell, Buffer, Number, Cursor : Word;
   end record;
   procedure Start (CID : out Word; Rx, Tx : out Queue);
   procedure Submit (Q : in out Queue; Bytes : Word);
   procedure Collect (Q : Queue; Bytes : out Word);
end Virtio;
