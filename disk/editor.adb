with Channels; use Channels;
procedure Editor with SPARK_Mode, No_Return, Global => (In_Out => Bus) is
   Last, Serial : Word := 0;
   Ticket : Word;
   Request, Reply : Message;

   procedure Call (M : Message; Answer : out Message) is
   begin
      Serial := Serial + 1;
      Send (Up_Out, Serial, M, 1);
      Await (Up_In, Serial);
      Read (Up_In + 8, Answer);
   end Call;

   subtype Offset is Natural range 0 .. 1023;
   function Byte_At (M : Message; I : Offset) return Word is
     (M (13 + I/8) / 2**(8*(I mod 8)) mod 256);

   procedure Edit (Answer : out Message) is
      Change : Message;
      Start, Cut, Inserted, Length : Natural range 0 .. 1024;
      Value : Word;
   begin
      -- A real read, local splice, then a conditional write. The service
      -- checks the endpoint and revision independently on both calls.
      Change := Request;
      Change (0) := Fetch;
      Call (Change, Answer);
      if Answer (0) /= OK then return; end if;
      if Answer (1) /= Request (1) then Reset (Answer, Stale); return; end if;
      if Request (2) > Answer (4) or else Request (3) > Answer (4) - Request (2)
        or else Request (4) > 1024 or else Answer (4) > 1024
      then
         Reset (Answer, Invalid);
         return;
      end if;
      Start := Natural (Request (2));
      Cut := Natural (Request (3));
      Inserted := Natural (Request (4));
      Length := Natural (Answer (4));
      if Start + Cut > Length or else Length - Cut + Inserted > 1024 then
         Reset (Answer, Invalid);
         return;
      end if;
      Change (0) := Save;
      Change (4) := Word (Length - Cut + Inserted);
      for I in 13 .. 140 loop
         Change (I) := 0;
      end loop;
      for I in 0 .. Length - Cut + Inserted - 1 loop
         if I < Start then
            Value := Byte_At (Answer, I);
         elsif I < Start + Inserted then
            Value := Byte_At (Request, I - Start);
         else
            Value := Byte_At (Answer, I - Inserted + Cut);
         end if;
         Change (13 + I/8) := Change (13 + I/8) or Value * 2**(8*(I mod 8));
      end loop;
      Call (Change, Answer);
   end Edit;
begin
   loop
      Ticket := Load (Down_In);
      if Ticket = Last then
         Sleep;
      else
         Read (Down_In + 8, Request);
         if Request (0) = Splice then
            Edit (Reply);
         else
            -- Even a publication request crosses the real editor endpoint.
            Call (Request, Reply);
         end if;
         Send (Down_Out, Ticket, Reply, 0);
         Last := Ticket;
      end if;
   end loop;
end Editor;
