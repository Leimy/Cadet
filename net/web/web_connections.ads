with Web_Packets; use Web_Packets;
--  Connection buffers reside in this actor's private data window.
package Web_Connections with SPARK_Mode is
   type Phase is (Free, Await_Ack, Reading, Sending);
   type Connection is record
      State : Phase;
      IP : Serial;
      Peer : Half;
      Seen : Word;
      Initial, Expected, Base : Serial;
      Sent : Natural range 0 .. 513;
      Peer_End : Boolean;
      MSS : Positive range 1 .. 536;
      Buffer : Packet;
   end record;
   Clients : array (Slot) of Connection;
end Web_Connections;
