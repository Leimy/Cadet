with Pages; use Pages;
with Images;
--  EL0 assembly boundary. Environment models the UART, kernel calls and
--  shared memory. Waiting for input or an interrupt may block indefinitely.
package Desktop_Ports with SPARK_Mode is
   Environment : Word with Import, Volatile, Async_Readers, Async_Writers, Effective_Writes;
   --  The install operation consumes both windows before returning.
   type Words is array (Natural range <>) of Word;
   Staging : Images.Buffer with Import, External_Name => "segments";
   Startup : Words (0 .. 511) with Import, External_Name => "startup_page";
   type Report is record
      Status, Value, Left, Tag : Word;
   end record with Convention => C;
   procedure Control (Op, Id, A, B, D : Word; R : out Report)
     with Import, Convention => C, External_Name => "control",
       Global => (In_Out => Environment, Input => (Staging, Startup)), Always_Terminates => False;
   procedure Fail with Import, Convention => C, External_Name => "__gnat_last_chance_handler",
     No_Return, Global => (In_Out => Environment);
   procedure Pause_Turn with Import, Convention => C, External_Name => "pause_turn",
     Global => (In_Out => Environment), Always_Terminates => False;
   function Swap (Address, Expected, Desired : Word) return Word
     with Import, Convention => C, External_Name => "exchange_if_equal",
       Side_Effects, Global => (In_Out => Environment), Always_Terminates => False;
   procedure Notify_Peer (Port : Word)
     with Import, Convention => C, External_Name => "notify_peer",
       Global => (In_Out => Environment), Always_Terminates;
   procedure Notify_Owner with Import, Convention => C, External_Name => "notify_owner",
     Global => (In_Out => Environment), Always_Terminates;
   function Core return Word with Import, Convention => C, External_Name => "core",
     Volatile_Function, Global => (Input => Environment);
   function Readable return Word with Import, Convention => C, External_Name => "readable",
     Volatile_Function, Global => (Input => Environment);
   function Arm_Input return Word with Import, Convention => C, External_Name => "arm_input",
     Side_Effects, Global => (In_Out => Environment), Always_Terminates;
   procedure Init with Import, Convention => C, External_Name => "uart_start",
     Global => (In_Out => Environment), Always_Terminates => False;
   function Octet return Word with Import, Convention => C, External_Name => "octet",
     Side_Effects, Global => (In_Out => Environment), Always_Terminates => False;
   --  Last marks the final word of a bounded batch. PL011 ignores it.
   procedure Transmit (V, Last : Word) with Import, Convention => C, External_Name => "transmit_word",
     Global => (In_Out => Environment), Always_Terminates => False;
   function Stamp return Word with Import, Convention => C, External_Name => "stamp",
     Volatile_Function, Global => (Input => Environment);
   function Load (Address : Word) return Word
     with Import, Convention => C, External_Name => "acquire_word",
       Volatile_Function, Global => (Input => Environment);
   procedure Store (Address, Data : Word)
     with Import, Convention => C, External_Name => "release_word",
       Global => (In_Out => Environment), Always_Terminates;
end Desktop_Ports;
