with Channels; use Channels;
with Virtblk;
procedure Driver with SPARK_Mode, No_Return, Global => (In_Out => Bus) is
   -- The private issuer is the collection owner. Only it can select
   -- the administrative lane. Client replies never become commands.
   Request : constant Word := 16#400C_5000#;
   Reply   : constant Word := 16#400C_4000#;
   Q : Virtblk.Queue;
   Frame, Transferred : Word := 0;
   Next, Role, Op, Sector, Count, Result, Length : Word;
   Waiting, Owner : Boolean := False;
   Success : Boolean;
   M : Message;

   procedure Respond (Seq : Word; Answer : Message) is
   begin
      Write (Reply + 32, Answer);
      Store (Reply + 24, 1136);
      Frame := Seq;
      Store (Reply + 16, Frame);
      Store (Reply + 8, Frame);
   end Respond;
begin
   Virtblk.Start (Q);
   Store (Reply, 1);
   loop
      Next := Load (Up_In + IO_Offset);
      if Next /= Transferred then
         -- Only the Space service can reach the block endpoint.
         Op := Load (Up_In + IO_Offset + 8);
         Sector := Load (Up_In + IO_Offset + 16);
         Count := Load (Up_In + IO_Offset + 24);
         Virtblk.Transfer (Q, Op, Sector, Count, Success);
         Store (Up_Out + IO_Offset + 8, (if Success then OK else IO_Error));
         Transferred := Next;
         Store (Up_Out + IO_Offset, Next);
         Signal (1);
      elsif Waiting then
         Result := Load (if Owner then Up_In else Down_In);
         if Result = Frame + 1 then
            Read ((if Owner then Up_In else Down_In) + 8, M);
            Respond (Result, M);
            Waiting := False;
         else
            Sleep;
         end if;
      else
         Next := Load (Request);
         if Next = Frame + 1 then
            Length := Load (Request + 8);
            Role := Load (Request + 16);
            Read (Request + 24, M);
            if Length /= 1145 or Role > 1 then
               Reset (M, Invalid);
               Respond (Next, M);
            else
               Owner := Role = 1;
               if Owner then
                  Send (Up_Out, Next, M, 1);
               else
                  Send (Down_Out, Next, M, 0);
               end if;
               Waiting := True;
            end if;
         else
            Sleep;
         end if;
      end if;
   end loop;
end Driver;
