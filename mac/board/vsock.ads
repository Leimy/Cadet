with Pages; use Pages;
--  One instance per serial actor. These exports implement Desktop_Ports
--  at EL0, sharing its calling convention with the PL011 board.
package Vsock with SPARK_Mode is
   --  The supervisor must first stop the sole producer. A dead actor
   --  alone says nothing about outstanding device writes.
   type Reset_State is private;
   function Released (State : Reset_State) return Boolean;
   procedure Begin_Reset (State : out Reset_State)
     with Post => not Released (State);
   procedure Poll_Reset (State : in out Reset_State; Limit : Natural)
     with Pre => not Released (State),
       Post => (if Limit = 0 then not Released (State));
   subtype Local_Port is Word range 49152 .. 65535;
   --  The supervisor allocates increasing local ports without reuse.
   procedure Open (Port : Local_Port);
   function Stale_Packets return Word;
   procedure Init with Export, Convention => C, External_Name => "uart_start";
   function Readable return Word with Export, Convention => C, External_Name => "readable";
   function Arm_Input return Word with Export, Convention => C, External_Name => "arm_input",
     Side_Effects;
   function Octet return Word with Export, Convention => C, External_Name => "octet",
     Side_Effects;
   procedure Transmit (V, Last : Word) with Export, Convention => C,
     External_Name => "transmit_word";
private
   type Reset_State is (Idle, Waiting, Scrubbed);
   function Released (State : Reset_State) return Boolean is (State = Scrubbed);
end Vsock;
