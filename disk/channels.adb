package body Channels with SPARK_Mode is
   procedure Read (Address : Word; M : out Message) is
   begin
      for I in Field loop
         M (I) := Load (Address + Word (I)*8);
      end loop;
   end Read;

   procedure Write (Address : Word; M : Message) is
   begin
      for I in Field loop
         Store (Address + Word (I)*8, M (I));
      end loop;
   end Write;

   procedure Send (Address, Ticket : Word; M : Message; Port : Integer) is
   begin
      Write (Address + 8, M);
      Store (Address, Ticket);
      Signal (Port);
   end Send;

   procedure Await (Address, Ticket : Word) is
      Seen : Word;
   begin
      loop
         Seen := Load (Address);
         exit when Seen = Ticket;
         Sleep;
      end loop;
   end Await;

   procedure Reset (M : out Message; Status : Word) is
   begin
      M := (0 => Status, others => 0);
   end Reset;
end Channels;
