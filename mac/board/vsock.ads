with Pages; use Pages;
--  One instance per serial actor. These exports implement Desktop_Ports
--  at EL0, sharing its calling convention with the PL011 board.
package Vsock with SPARK_Mode is
   procedure Init with Export, Convention => C, External_Name => "uart_start";
   function Readable return Word with Export, Convention => C, External_Name => "readable";
   function Arm_Input return Word with Export, Convention => C, External_Name => "arm_input",
     Side_Effects;
   function Octet return Word with Export, Convention => C, External_Name => "octet",
     Side_Effects;
   procedure Transmit (V, Last : Word) with Export, Convention => C,
     External_Name => "transmit_word";
end Vsock;
