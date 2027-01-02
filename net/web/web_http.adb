with Web_Sites; use Web_Sites;
with Web_Packets; use Web_Packets;
with Web_Channels; use Web_Channels;
procedure Web_HTTP (Startup : Word) with SPARK_Mode is
   pragma Unreferenced (Startup);
   CRLF : constant String := Character'Val (13) & Character'Val (10);
   Site : State;
   Seq, Console, Accepted : Word := 0;
   Update : Boolean;
   P : Packet;

   function Match (B : Frame; N, Pos : Size; Text : String; Fold : Boolean := False)
                   return Boolean is
      V : Byte;
   begin
      if Text'Length > N - Pos then return False; end if;
      for I in 0 .. Text'Length - 1 loop
         V := B (Pos + I);
         if Fold and V in 65 .. 90 then V := V + 32; end if;
         if Natural (V) /= Character'Pos (Text (Text'First + I)) then return False; end if;
      end loop;
      return True;
   end Match;

   procedure Respond (Status, Content : String; Head : Boolean; Allow : Boolean := False;
                      Revision : Word := 0)
     with Pre => Status'Length <= 40 and Content'Length <= 320
   is
      procedure Append (S : String) is
      begin
         for C of S loop
            if P.N < 512 then
               P.B (P.N) := Byte (Character'Pos (C));
               P.N := P.N + 1;
            end if;
         end loop;
      end Append;
      N : constant Natural := Content'Length;
      Value : Word := Revision;
      Number : String (1 .. 20) := (others => '0');
   begin
      P.N := 0;
      Append ("HTTP/1.1 "); Append (Status); Append (CRLF);
      Append ("Connection: close" & CRLF & "Content-Type: text/html" & CRLF);
      if Allow then Append ("Allow: GET, HEAD" & CRLF); end if;
      if Revision /= 0 then
         Append ("X-Cadet-Revision: ");
         for I in reverse Number'Range loop
            Number (I) := Character'Val (48 + Value mod 10);
            Value := Value / 10;
            if Value = 0 then Append (Number (I .. Number'Last)); exit; end if;
         end loop;
         Append (CRLF);
      end if;
      Append ("Content-Length: ");
      if N >= 100 then Append ((1 => Character'Val (48 + (N / 100) mod 10))); end if;
      if N >= 10 then Append ((1 => Character'Val (48 + (N / 10) mod 10))); end if;
      Append ((1 => Character'Val (48 + N mod 10)));
      Append (CRLF & CRLF);
      if not Head then Append (Content); end if;
   end Respond;

   procedure Dispatch (Page : Snapshot) is
      B : Frame renames P.B;
      N : constant Size := P.N;
      Head : constant Boolean := Match (B, N, 0, "HEAD ");
      Get_Method : constant Boolean := Match (B, N, 0, "GET ");
      Host, HTTP11, Root : Boolean := False;
      I, J, Start : Size := 0;
      procedure Bad is
      begin
         Respond ("400 Bad Request", "Bad request", Head);
      end Bad;
   begin
      if N >= 1024 and then not Match (B, N, N - 4, CRLF & CRLF) then
         Respond ("431 Request Header Fields Too Large", "Header too large", Head);
         return;
      end if;
      if N < 14 or else not Match (B, N, N - 4, CRLF & CRLF) then Bad; return; end if;
      while I < N and then B (I) /= 32 loop I := I + 1; end loop;
      if I = 0 or else I + 1 >= N or else B (I + 1) /= 47 then Bad; return; end if;
      I := I + 1;
      Root := I + 1 < N and then B (I + 1) = 32;
      while I < N and then B (I) /= 32 loop I := I + 1; end loop;
      HTTP11 := Match (B, N, I, " HTTP/1.1" & CRLF);
      if I + 11 > N or else (not HTTP11 and then not Match (B, N, I, " HTTP/1.0" & CRLF))
      then Bad; return; end if;
      I := I + 11;
      while I < N - 2 loop
         Start := I;
         while I < N and then B (I) not in 13 | 10 loop I := I + 1; end loop;
         if I = Start or else I + 2 > N - 2 or else not Match (B, N, I, CRLF) then Bad; return; end if;
         J := Start;
         while J < I and then B (J) /= 58 loop
            if B (J) <= 32 then Bad; return; end if;
            J := J + 1;
         end loop;
         if J = I or J = Start then Bad; return; end if;
         if Match (B, N, Start, "host:", True) then
            J := J + 1;
            while J < I and then B (J) in 9 | 32 loop J := J + 1; end loop;
            if Host or J = I then Bad; return; end if;
            Host := True;
         elsif Match (B, N, Start, "transfer-encoding:", True)
           or Match (B, N, Start, "content-length:", True) then Bad; return;
         end if;
         I := I + 2;
      end loop;
      if I /= N - 2 or (HTTP11 and not Host) then Bad;
      elsif not (Get_Method or Head) then Respond ("405 Method Not Allowed", "Read only", False, True);
      elsif Root and Page.Revision = 0 then Respond ("503 Service Unavailable", "No site", Head);
      elsif Root then Respond ("200 OK", Page.HTML (1 .. Page.Length), Head, Revision => Page.Revision);
      else Respond ("404 Not Found", "Not found", Head);
      end if;
   end Dispatch;

   procedure Request is
      Tag : constant Context := P.Tag;
      Index : Handle;
   begin
      P.Tag := 0;
      if Tag = 0 then
         Dispatch (Site.Pages (Site.Head));
      elsif Tag in Slot then
         Site.Pins (Tag) := Site.Head;
         P.N := 0;
      elsif Tag <= Abandon then
         Index := Site.Pins (Tag - Finish);
         Site.Pins (Tag - Finish) := 0;
         if Index = 0 then P.N := 0;
         else Dispatch (Site.Pages (Index)); end if;
      else
         Site.Pins (Tag - Abandon) := 0;
         P.N := 0;
      end if;
   end Request;
begin
   loop
      Next (Seq, Console, Update, P);
      if Update then
         Publish (Site, P, Console, Accepted);
         Acknowledge (Console, Accepted);
      else
         Request;
         Reply (Seq, P);
      end if;
   end loop;
end Web_HTTP;
