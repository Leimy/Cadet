with Web_Packets; use Web_Packets;
with Web_Channels; use Web_Channels;

--  Untagged point-to-point Ethernet. One address, ARP and unfragmented TCP.
procedure Web_IPv4 (Startup : Word) with SPARK_Mode is
   pragma Unreferenced (Startup);
   Local : constant Serial := 16#C000_0202#;
   MAC : constant array (0 .. 5) of Byte := (82, 84, 0, 202, 222, 1);
   Seq, Calls : Word := 0;
   P, Segment : Packet := Empty;
   procedure Process is
      B : Frame renames P.B;
      Length : Natural;
      Peer : Serial;
      N : constant Size := P.N;
   begin
      P.N := 0;
      if N < 42 then return; end if;
      if Get (B, 12) = 16#806# then
         if Get (B, 14) /= 1 or Get (B, 16) /= 2048 or Get (B, 18) /= 16#604#
           or Get (B, 20) /= 1 or Read32 (B, 38) /= Local then return; end if;
         for I in MAC'Range loop
            if B (6 + I) /= B (22 + I) then return; end if;
         end loop;
         Put (B, 20, 2);
         for I in 0 .. 9 loop B (32 + I) := B (22 + I); end loop;
         for I in MAC'Range loop B (22 + I) := MAC (I); end loop;
         Write32 (B, 28, Local);
         P.N := 42;
      elsif Get (B, 12) = 2048 then
         for I in MAC'Range loop
            if B (I) /= MAC (I) then return; end if;
         end loop;
         Length := Get (B, 16);
         if B (14) /= 69 or B (22) = 0 or B (23) /= 6
           or Get (B, 20) not in 0 | 16384 or Length not in 40 .. N - 14
           or Read32 (B, 30) /= Local or Check (B, 14, 20) /= 0 then return; end if;
         Peer := Read32 (B, 26);
         Segment.N := Length - 12;
         for I in 0 .. Segment.N - 1 loop Segment.B (I) := B (26 + I); end loop;
         Ask (Calls, Segment);
         if Segment.N not in 28 .. 1488 then return; end if;
         P.N := 26 + Segment.N;
         for I in 8 .. Segment.N - 1 loop B (26 + I) := Segment.B (I); end loop;
         Write32 (B, 26, Local);
         Write32 (B, 30, Peer);
         Put (B, 16, P.N - 14);
         B (22) := 64;
         Put (B, 24, 0);
         Put (B, 24, Check (B, 14, 20));
      else return;
      end if;
      for I in MAC'Range loop B (I) := B (6 + I); B (6 + I) := MAC (I); end loop;
      for I in P.N .. 59 loop B (I) := 0; end loop;
      P.N := Size'Max (60, P.N);
   end Process;
begin
   loop
      Seq := Seq + 1;
      Receive (Seq, P);
      Process;
      Reply (Seq, P);
   end loop;
end Web_IPv4;
