with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
package Network with SPARK_Mode is
   Ticket : constant Word := Word'Last - 8;
   --  The guest uses explicit selectors on the single serial link.
   Combined : constant Word := Word'Last - 1;
   Persistent : constant Word := Word'Last - 2;
   Ethernet : constant Word := 16#4341_4445_5455_4450#;
   subtype Message is Words (0 .. 4);
   procedure Open (Serial : in out Link; Rate, Count : Word; With_Desktop, With_Volume : Boolean);
   --  Read the next command while servicing Ethernet interrupts.
   procedure Read_Command (Serial : in out Link; Msg : out Message);
   procedure Execute (Serial : in out Link; Msg : Message);
   procedure Close (Serial : in out Link);
end Network;
