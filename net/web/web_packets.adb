package body Web_Packets with SPARK_Mode is
   procedure Put (B : in out Frame; I : Natural; V : Half) is
   begin
      B (I) := Byte (V / 256);
      B (I + 1) := Byte (V mod 256);
   end Put;

   procedure Write32 (B : in out Frame; I : Natural; V : Serial) is
   begin
      Put (B, I, Half (V / 65536));
      Put (B, I + 2, Half (V mod 65536));
   end Write32;

   function Check (B : Frame; I, N : Size; Seed : Half := 0) return Half is
      Sum : Natural := Seed;
   begin
      for J in 0 .. N / 2 - 1 loop
         pragma Loop_Invariant (Sum <= (J + 1) * 65535);
         Sum := Sum + Get (B, I + 2 * J);
      end loop;
      if N mod 2 = 1 then Sum := Sum + Natural (B (I + N - 1)) * 256; end if;
      Sum := Sum mod 65536 + Sum / 65536;
      Sum := Sum mod 65536 + Sum / 65536;
      return 65535 - Sum;
   end Check;
end Web_Packets;
