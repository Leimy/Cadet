with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;
with Services; use Services;
package Network with SPARK_Mode is
   Ticket : constant Word := Word'Last - 8;
   --  The guest uses explicit selectors on the single serial link.
   Combined : constant Word := Word'Last - 1;
   Persistent : constant Word := Word'Last - 2;
   Application : constant Word := Word'Last - 3;
   Ethernet : constant Word := 16#4341_4445_5455_4450#;
   subtype Message is Words (0 .. 4);
   procedure Open (Serial : in out Link; Rate, Count : Word; With_Desktop, With_Volume : Boolean;
                   With_Mailbox : Boolean := False);
   --  Read the next command while servicing Ethernet interrupts.
   procedure Read_Command (Serial : in out Link; Msg : out Message);
   procedure Open_Storage (Serial : in out Link);
   procedure Submit (Serial : in out Link; Size : Word);
   procedure Execute (Serial : in out Link; Msg : Message);
   --  Headless client. Exchange one bounded CS1 datagram entirely
   --  through the existing NIC/UDP actors, without staging it on UART.
   subtype Packet is Words (1 .. 184);
   procedure Exchange (Data : in out Packet; Length : in out Word)
     with Pre => Length in 38 .. 1472,
          Post => Length in 38 .. 1472;
   procedure Close (Serial : in out Link);
end Network;
