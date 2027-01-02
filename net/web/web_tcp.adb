with Web_Connections; use Web_Connections;
with Web_Packets; use Web_Packets;
with Web_Channels; use Web_Channels;

--  Passive IPv4 endpoint. One bounded request and one cached response per
--  connection. The HTTP actor sees request bytes only, never TCP control.
procedure Web_TCP (Startup : Word) with SPARK_Mode is
   Port : constant := 8080;
   Max_Header : constant := 1024;
   Hz : constant Word := Load (Startup + 32);
   Seq, Calls : Word := 0;
   P : Packet := Empty;

   --  Ignore unknown well-formed SYN options. We advertise no scaling,
   --  timestamps or selective acknowledgements.
   function Peer_MSS (B : Frame; First : Natural) return Half
     with Pre => First in 28 .. 68, Post => Peer_MSS'Result <= 536
   is
      I : Natural := 28;
      N : Natural;
   begin
      while I < First loop
         pragma Loop_Invariant (I in 28 .. First);
         pragma Loop_Variant (Increases => I);
         case B (I) is
            when 0 => exit;
            when 1 => I := I + 1;
            when others =>
               if I + 1 >= First then return 0; end if;
               N := Natural (B (I + 1));
               if N < 2 or I + N > First then return 0; end if;
               if B (I) = 2 then
                  return (if N = 4 then Half'Min (536, Get (B, I + 2)) else 0);
               end if;
               I := I + N;
         end case;
      end loop;
      return 536;
   end Peer_MSS;

   procedure Emit (C : Connection; S : Serial; Flags : Byte;
                   From, Count : Natural := 0)
     with Pre => From <= 512 and then Count <= 512 and then From + Count <= 512
   is
      B : Frame renames P.B;
   begin
      --  Keep the address pair for the pseudo-header. IPv4 swaps it.
      Put (B, 8, Port);
      Put (B, 10, C.Peer);
      Write32 (B, 12, S);
      Write32 (B, 16, C.Expected);
      B (20) := 80;
      B (21) := Flags;
      Put (B, 22, (if C.State = Sending then 0 else Max_Header - Natural'Min (Max_Header, C.Buffer.N)));
      Put (B, 24, 0);
      Put (B, 26, 0);
      P.N := 28 + Count;
      if Flags = 18 then
         B (20) := 96;
         Put (B, 28, 16#0204#);
         Put (B, 30, Max_Header);
         P.N := 32;
      else
         for I in 0 .. Count - 1 loop B (28 + I) := C.Buffer.B (From + I); end loop;
      end if;
      Put (B, 24, Check (B, 0, P.N, P.N - 2));
   end Emit;

   --  A whole request needs one turn. For a split request, retain
   --  its application context from the first accepted byte until
   --  dispatch, reset or expiry. Keep control tags out of wire data.
   procedure Context_Change (Tag : Context)
     with Post => Calls = Calls'Old + 1
   is
      Control : Packet := Empty;
   begin
      Control.Tag := Tag;
      Ask (Calls, Control);
   end Context_Change;

   procedure Serve (C : in out Connection; Id : Slot; S, Ack : Serial; Flags : Byte;
                    First, Last : Size; Window : Half)
     with Pre => First in 28 .. 68 and First <= Last and Last <= 1488,
       Post => (if C'Old.State = Sending then
                  Calls = Calls'Old and C.State in Sending | Free and C.Buffer = C'Old.Buffer)
         and (Calls = Calls'Old or Calls = Calls'Old + 1)
   is
      N : constant Natural := Last - First;
      A, Count : Natural;
      Done : Boolean := False;
      F : Byte := 16;
   begin
      if (Flags and 4) /= 0 then
         if S = C.Expected then
            if C.State = Reading and C.Buffer.N > 0 then Context_Change (Abandon + Id); end if;
            C.State := Free;
         end if;
         return;
      end if;
      if (Flags and 2) /= 0 then
         if C.State = Await_Ack and S = C.Initial and (Flags and 17) = 0 then
            Emit (C, C.Base - 1, 18);
         end if;
         return;
      end if;
      if (Flags and 16) = 0 or Ack - C.Base > Serial (C.Sent) then return; end if;
      A := Natural (Ack - C.Base);
      if C.State = Await_Ack then
         if S /= C.Expected then return; end if;
         C.State := Reading;
      end if;
      if C.State = Reading then
         if S /= C.Expected or N > Max_Header - Natural'Min (C.Buffer.N, Max_Header) then
            Emit (C, C.Base, 16);
            return;
         end if;
         if N = 0 and (Flags and 1) = 0 then return; end if;
         for I in First .. Last - 1 loop
            pragma Loop_Invariant (C.Buffer.N <= Max_Header - (Last - I));
            C.Buffer.B (C.Buffer.N) := P.B (I);
            C.Buffer.N := C.Buffer.N + 1;
            if C.Buffer.N >= 4 and then Get (C.Buffer.B, C.Buffer.N - 4) = 16#0D0A#
              and then Get (C.Buffer.B, C.Buffer.N - 2) = 16#0D0A# then Done := True; end if;
         end loop;
         C.Expected := C.Expected + Serial (N);
         if (Flags and 1) /= 0 then
            C.Expected := C.Expected + 1;
            C.Peer_End := True;
         end if;
         if not Done and not C.Peer_End and C.Buffer.N < Max_Header then
            if C.Buffer.N = N then Context_Change (Id); end if;
            Emit (C, C.Base, 16);
            return;
         end if;
         if C.Buffer.N > 0 then
            C.Buffer.Tag := (if C.Buffer.N = N then 0 else Finish + Id);
            Ask (Calls, C.Buffer);
         end if;
         if C.Buffer.N > 512 then C.State := Free; return; end if;
         C.State := Sending;
      elsif S = C.Expected and N = 0 and (Flags and 1) /= 0 and not C.Peer_End then
         C.Expected := C.Expected + 1;
         C.Peer_End := True;
      end if;
      --  Re-send unacknowledged bytes on duplicate input. Never run
      --  the application twice, including while its reply is outstanding.
      if C.Buffer.N > 512 then return; end if;
      if A > C.Buffer.N then
         if C.Peer_End then
            if (Flags and 1) /= 0 then Emit (C, Ack, 16); end if;
            C.State := Free;
         end if;
         return;
      end if;
      Count := Natural'Min (Window, Natural'Min (C.MSS, C.Buffer.N - A));
      if Count > 0 then F := F or 8; end if;
      if A + Count = C.Buffer.N and Count < Window then F := F or 1; end if;
      C.Sent := Natural'Max (C.Sent, A + Count + Natural (F and 1));
      Emit (C, Ack, F, A, Count);
   end Serve;

   procedure Process is
      N : constant Size := P.N;
      B : Frame renames P.B;
      First, Peer, MSS : Natural;
      Addr, S, Ack : Serial;
      Flags : Byte;
      Now : Word;
      Vacancy : Natural := 0;
   begin
      P.N := 0;
      if N not in 28 .. 1488 or Get (B, 10) /= Port or Get (B, 8) = 0 then return; end if;
      if Check (B, 0, N, N - 2) /= 0 then return; end if;
      First := 8 + 4 * Natural (B (20) / 16);
      if First not in 28 .. N then return; end if;
      Flags := B (21);
      Peer := Get (B, 8);
      Addr := Read32 (B, 0);
      S := Read32 (B, 12);
      Ack := Read32 (B, 16);
      Now := Counter;
      for I in Slot loop
         pragma Loop_Invariant (Vacancy in 0 .. Slot'Last);
         if Now - Clients (I).Seen > 30 * Hz then
            if Clients (I).State = Reading and Clients (I).Buffer.N > 0 then
               Context_Change (Abandon + I);
            end if;
            Clients (I).State := Free;
         end if;
         if Clients (I).State = Free then
            Vacancy := I;
         elsif Clients (I).IP = Addr and Clients (I).Peer = Peer then
            Clients (I).Seen := Now;
            Serve (Clients (I), I, S, Ack, Flags, First, N, Get (B, 22));
            return;
         end if;
      end loop;
      if Vacancy = 0 or (Flags and 23) /= 2 or First /= N then return; end if;
      MSS := Peer_MSS (B, First);
      if MSS not in 1 .. 536 then return; end if;
      Clients (Vacancy) := (Await_Ack, Addr, Peer, Now, S, S + 1,
        Serial (Now mod 2 ** 32) + Serial (Seq mod 2 ** 32) * 65537, 0, False, MSS, Empty);
      Emit (Clients (Vacancy), Clients (Vacancy).Base - 1, 18);
   end Process;
begin
   for C of Clients loop
      C := (Free, 0, 0, 0, 0, 0, 0, 0, False, 536, Empty);
   end loop;
   loop
      Seq := Seq + 1;
      Receive (Seq, P);
      Process;
      Reply (Seq, P);
   end loop;
end Web_TCP;
