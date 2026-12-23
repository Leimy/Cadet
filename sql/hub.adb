with Channels; use Channels;
with Virtblk;
-- The machine owns this one device. Two independent request sequences
-- let accounting make progress even when a client is stopped mid-write.
procedure Hub with SPARK_Mode, No_Return, Global => (In_Out => Bus) is
   Request : constant Word := 16#400C_5000#;
   Reply   : constant Word := 16#400C_4000#;
   Q : Virtblk.Queue;
   type Lane is record
      Sent, Done, Transferred : Word;
   end record;
   Client, Book : Lane := (others => 0);
   Busy : Boolean;

   procedure Serve (L : in out Lane; Port : Integer; Source, Target, Offset : Word) is
      Next, Op, Sector, Count, Ack, Command : Word;
      M : Message;
      Good : Boolean;
   begin
      Next := Load (Source + IO_Offset);
      Ack := Load (Source);
      Command := Load (Request + Offset);
      if Next /= L.Transferred then
         Op := Load (Source + IO_Offset + 8);
         Sector := Load (Source + IO_Offset + 16);
         Count := Load (Source + IO_Offset + 24);
         Virtblk.Transfer (Q, Op, Sector, Count, Good, Port = 0);
         Store (Target + IO_Offset + 8, (if Good then OK else IO_Error));
         L.Transferred := Next;
         Store (Target + IO_Offset, Next);
         Signal (Port);
         Busy := True;
      elsif L.Sent /= L.Done then
         if Ack = L.Sent then
            Read (Source + 8, M);
            Write (Reply + Offset + 32, M);
            L.Done := L.Sent;
            Store (Reply + Offset + 24, 1136);
            Store (Reply + Offset + 16, L.Done);
            Store (Reply + Offset + 8, L.Done);
            Busy := True;
         end if;
      elsif Command = L.Sent + 1 then
         Read (Request + Offset + 24, M);
         L.Sent := L.Sent + 1;
         Send (Target, L.Sent, M, Port);
         Busy := True;
      end if;
   end Serve;
begin
   Virtblk.Start (Q, True);
   Store (Reply, 1);
   loop
      Busy := False;
      Serve (Book,   1, Up_In,   Up_Out,   2048);
      Serve (Client, 0, Down_In, Down_Out, 0);
      if not Busy then Sleep; end if;
   end loop;
end Hub;
