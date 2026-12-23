with Channels; use Channels;
with Programs;
with Journal;
procedure Volume with SPARK_Mode, No_Return, Global => (In_Out => Bus) is
   P : Page;
   Req, Reply : Message;
   Owner_Last, Editor_Last, Ticket : Word := 0;
   A, B : Word;
   Loaded : Boolean := False;

   procedure Serve (Owner : Boolean) is
      Changed : Boolean;
      Result : Word;
   begin
      if not Loaded then
         Journal.Recover (Ticket, P, Result);
         if Result /= OK then Reset (Reply, Result); return; end if;
         Loaded := True;
      end if;
      if not Programs.Valid (P) then Reset (Reply, Damaged); return; end if;
      Programs.Apply (P, Owner, Req, Reply, Changed);
      if Changed then
         Journal.Commit (Ticket, P, Result);
         if Result /= OK then
            Loaded := False;
            Reset (Reply, IO_Error);
         end if;
      end if;
   end Serve;
begin
   for I in Page_Index loop P (I) := 0; end loop;
   loop
      A := Load (Down_In);
      B := Load (Up_In);
      if A /= Owner_Last then
         Read (Down_In + 8, Req);
         Serve (True);
         Send (Down_Out, A, Reply, 0);
         Owner_Last := A;
      elsif B /= Editor_Last then
         Read (Up_In + 8, Req);
         Serve (False);
         Send (Up_Out, B, Reply, 1);
         Editor_Last := B;
      else
         Sleep;
      end if;
   end loop;
end Volume;
