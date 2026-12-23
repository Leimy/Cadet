with Channels; use Channels;
-- Sponsored block front end. Pausing it cannot block the ledger's lane.
procedure Front with SPARK_Mode, No_Return, Global => (In_Out => Bus) is
   Sent, Done, Issued, Completed : Word := 0;
   Next, Op, Count, Result, Sector, Ack, Reply, Command : Word := 0;
   M : Message;
   procedure Copy (Source, Target, N : Word) is
      V : Word;
   begin
      for I in Page_Index loop
         exit when Word (I) >= N*64;
         V := Load (Source + IO_Offset + 32 + Word (I)*8);
         Store (Target + IO_Offset + 32 + Word (I)*8, V);
      end loop;
   end Copy;
begin
   loop
      Next := Load (Up_In + IO_Offset);
      Ack := Load (Down_In + IO_Offset);
      Reply := Load (Up_In);
      Command := Load (Down_In);
      if Issued /= Completed then
         if Ack = Issued then
            Result := Load (Down_In + IO_Offset + 8);
            if Result = OK and Op = Disk_Read then Copy (Down_In, Up_Out, Count); end if;
            Store (Up_Out + IO_Offset + 8, Result);
            Completed := Issued;
            Store (Up_Out + IO_Offset, Completed);
            Signal (1);
         else
            Sleep;
         end if;
      elsif Next /= Issued then
         Op := Load (Up_In + IO_Offset + 8);
         Count := Load (Up_In + IO_Offset + 24);
         Store (Down_Out + IO_Offset + 8, Op);
         Sector := Load (Up_In + IO_Offset + 16);
         Store (Down_Out + IO_Offset + 16, Sector);
         Store (Down_Out + IO_Offset + 24, Count);
         if Op = Disk_Write then Copy (Up_In, Down_Out, Count); end if;
         Issued := Next;
         Store (Down_Out + IO_Offset, Issued);
         Signal (0);
      elsif Sent /= Done then
         if Reply = Sent then
            Read (Up_In + 8, M);
            Done := Sent;
            Send (Down_Out, Done, M, 0);
         else
            Sleep;
         end if;
      elsif Command = Sent + 1 then
         Read (Down_In + 8, M);
         Sent := Sent + 1;
         Send (Up_Out, Sent, M, 1);
      else
         Sleep;
      end if;
   end loop;
end Front;
