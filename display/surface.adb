with Virtio; use Virtio;
package body Surface with SPARK_Mode is
   procedure Serve (Pair, Ticket : Word) is
      Rx, Tx : Queue;
      CID, Packet, Payload : Word;
      Sent, Forwarded, Window : U32 := 0;
      Opened, Ack : Boolean := False;
      Message : Call := (Pair, Ticket);

      procedure Send (Op, Length : Word) with Pre => Length <= 16340 is
         Used : Word;
      begin
         Write32 (Packet + 24, Length);
         Write16 (Packet + 30, Op);
         Submit (Tx, 44 + Length);
         Collect (Tx, Used);
         if Used > 44 + Length then Fail; end if;
      end Send;

      procedure Receive is
         P : constant Word := Rx.Buffer;
         Count, V, Op, Len : Word;
      begin
         Collect (Rx, Count);
         if Count < 44 or Count > 16384 then Fail; end if;
         V := Read32 (P);
         if V /= 2 then Fail; end if;
         V := Read32 (P + 4);
         if V /= 0 then Fail; end if;
         V := Read32 (P + 8);
         if V /= CID mod 2 ** 32 then Fail; end if;
         V := Read32 (P + 12);
         if V /= CID / 2 ** 32 then Fail; end if;
         V := Read32 (P + 16);
         if V /= 9004 then Fail; end if;
         V := Read32 (P + 20);
         if V /= 49152 then Fail; end if;
         V := Read16 (P + 28);
         if V /= 1 then Fail; end if;
         Len := Read32 (P + 24);
         if Len /= Count - 44 then Fail; end if;
         Op := Read16 (P + 30);
         V := Read32 (P + 36);
         Window := U32 (V);
         V := Read32 (P + 40);
         Forwarded := U32 (V);
         if Op = 2 and not Opened and Len = 0 then
            Opened := True;
         elsif Op = 5 and Opened and Len = 1 then
            V := Read8 (P + 44);
            if V /= 6 then Fail; end if;
            Ack := True;
         elsif Op = 7 and Len = 0 then
            Send (6, 0);
         elsif Op /= 6 or Len /= 0 then
            Fail;
         end if;
         Submit (Rx, 16384);
      end Receive;

      procedure Flush (Length : Word) with Pre => Length <= 16340 is
      begin
         if Sent - Forwarded > Window or else
           Window - (Sent - Forwarded) < U32 (Length)
         then
            Send (7, 0);
            while Sent - Forwarded > Window or else
              Window - (Sent - Forwarded) < U32 (Length)
            loop
               Receive;
            end loop;
         end if;
         Send (5, Length);
         Sent := Sent + U32 (Length);
      end Flush;
   begin
      Start (CID, Rx, Tx);
      Packet := Tx.Buffer;
      Payload := Packet + 44;
      Write32 (Packet, CID);
      Write32 (Packet + 4, CID / 2 ** 32);
      Write32 (Packet + 8, 2);
      Write32 (Packet + 12, 0);
      Write32 (Packet + 16, 49152);
      Write32 (Packet + 20, 9004);
      Write16 (Packet + 28, 1);
      Write32 (Packet + 32, 0);
      Write32 (Packet + 36, 8192);
      Write32 (Packet + 40, 0);
      Send (1, 0);
      while not Opened loop Receive; end loop;

      -- libdraw loadimage, local image zero and one opaque BGRA row.
      for T in Ticket_No loop
         if Message.Ticket /= T then Fail; end if;
         declare
            X : constant Word := Column (T);
            Y : constant Word := Row (T);
            At_Pixel : constant Word := Payload + 21 + 4 * X;
         begin
            if X = 0 then
               Write8 (Payload, Character'Pos ('y'));
               Write32 (Payload + 1, 0);
               Write32 (Payload + 5, 0);
               Write32 (Payload + 9, Y);
               Write32 (Payload + 13, Width);
               Write32 (Payload + 17, Y + 1);
            end if;
            Write32 (At_Pixel, Message.Pair or 16#FF00_0000#);
            Write32 (At_Pixel + 4, Message.Pair / 2 ** 32 or 16#FF00_0000#);
            if X = Width - 2 then Flush (21 + Width * 4); end if;
         end;
         if T = Ticket_No'Last then
            Write8 (Payload, Character'Pos ('v'));
            Flush (1);
            while not Ack loop Receive; end loop;
         end if;
         Message := Reply (T);
      end loop;
      Fail;
   end Serve;
end Surface;
