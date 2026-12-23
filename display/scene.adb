package body Scene with SPARK_Mode is
   procedure Pixels (Pair : Word)
     with Import, Convention => C, External_Name => "pixels",
          Global => (In_Out => Hardware), Always_Terminates;

   type Palette is record
      Zenith, Horizon, Sun, Far, Near, Water, Shore, Light : Word;
   end record;
   Dusk : constant Palette :=
     (16#382462#, 16#FF805C#, 16#FFF4AF#, 16#8B4969#, 16#432F55#,
      16#4D396E#, 16#151C39#, 16#FFC078#);
   Night : constant Palette :=
     (16#0A103A#, 16#3183AC#, 16#D2F9EB#, 16#244679#, 16#1A2A56#,
      16#112249#, 16#080F29#, 16#76DBDB#);
   Dawn : constant Palette :=
     (16#48689F#, 16#FFC193#, 16#FFFADA#, 16#AB7893#, 16#4F596E#,
      16#5384A3#, 16#142F44#, 16#FFE1B3#);

   subtype Percent is Integer range 0 .. 100;
   function Mix (A, B : Word; P : Percent) return Word is
      function Channel (D : Word) return Word is
        (((A / D mod 256) * Word (100 - P) + (B / D mod 256) * Word (P)) / 100)
        with Pre => D /= 0;
   begin
      return Channel (65536) * 65536 + Channel (256) * 256 + Channel (1);
   end Mix;

   subtype X_Pos is Integer range 0 .. 383;
   subtype Y_Pos is Integer range 0 .. 239;
   function Noise (X : X_Pos; Y : Y_Pos) return Integer
     with Post => Noise'Result in 0 .. 255
   is
      N : U32 := U32 (X + 397 * Y) * 16#9E37_79B9#;
   begin
      N := (N xor (N / 65536)) * 16#45D9_F3B#;
      return Integer (N / 2 ** 24);
   end Noise;

   -- A coastal light at the end of a pine-covered headland.
   function Pixel (X : X_Pos; Y : Y_Pos; P : Palette; Moon : Boolean) return Word is
      Sun_X : constant Integer := (if Moon then 245 else 260);
      Sun_Y : constant Integer := (if Moon then 55 else 93);
      DX : constant Integer := X - Sun_X;
      DY : constant Integer := Y - Sun_Y;
      D2 : constant Integer := DX * DX + DY * DY;
      Shine : constant Integer := Noise (X / 7, Y);
      Grain : constant Integer := Noise (X, Y);
      Far : constant Integer := 125 - abs (X - 221) / 8
        - abs (X mod 78 - 39) * 2 / 3 - abs ((X + 7) mod 26 - 13) / 2
        + Noise (X / 2, 0) mod 4;
      Near : constant Integer := 153 - abs (X - 257) / 5
        - abs ((X + 25) mod 109 - 54) / 3 - abs (X mod 21 - 10) / 2;
      Ridge : constant Integer := 191 - abs (X - 176) / 9
        - abs ((X + 21) mod 74 - 37) / 3 + Grain mod 3;
      C : Word;
   begin
      if Y < 143 then
         C := Mix (P.Zenith, P.Horizon, Y * 100 / 143);
         C := Mix (C, P.Light, 18_000 / (600 + D2 / 2));
         if D2 <= (if Moon then 361 else 784) then
            C := P.Sun;
         elsif Grain = 0 and Y < (if Moon then 88 else 35) then
            C := Mix (C, P.Sun, 60);
         elsif Y in 64 .. 110 and Shine > 231 and Noise (X / 46, Y) > 176 then
            C := Mix (C, P.Light, 37);
         end if;
         if Y >= Far then
            C := P.Far;
            if Y < Far + (X mod 11) / 2 and Far < 99 then C := Mix (C, P.Sun, 40); end if;
         end if;
         if Y >= Near then C := P.Near; end if;
      else
         C := Mix (P.Horizon, P.Water, 30 + (Y - 143) * 70 / 96);
         if (abs DX < 12 + Shine mod 38 and Shine > 156 and Y mod 3 /= 0)
           or else (abs DX < 8 and Shine > 98)
         then
            C := Mix (P.Light, P.Sun, Shine mod 70);
         elsif Shine < 30 then
            C := Mix (C, P.Near, 36);
         end if;
      end if;

      if Y >= Ridge and X <= 187 then C := P.Shore; end if;
      if X < 82 then
         declare
            H : constant Integer := 46 + Noise (X / 14, 22) mod 48 - X / 3;
            V : constant Integer := Y - (166 - H);
            R : constant Integer := abs (X mod 14 - 7);
         begin
            if V >= 0 and (R = 0 or R * 6 <= V - V mod 13 / 2 + Grain mod 5) then
               C := P.Shore;
            end if;
         end;
      end if;

      -- Tapered tower, gallery, lantern and roof.
      if Y in 108 .. 184 and abs (X - 134) <= 5 + (Y - 108) / 15 then
         C := (if X <= 132 or Y in 133 .. 144 then P.Near else P.Sun);
      end if;
      if (Y in 105 .. 109 and abs (X - 134) <= 11) or
        (Y in 93 .. 104 and abs (X - 134) <= 6) or
        (Y in 85 .. 93 and abs (X - 134) <= Y - 85) or
        (X = 134 and Y in 81 .. 86) or
        (X in 135 .. 137 and Y in 119 .. 124 | 154 .. 159)
      then C := P.Shore; end if;
      if Y in 95 .. 102 and abs (X - 134) <= 4 then C := 16#FFE6A0#; end if;
      if Y > 218 + (X mod 32) / 3 + Grain mod 4 - abs (X - 220) / 8 then
         C := P.Shore;
      end if;
      return C;
   end Pixel;

   procedure Render (Theme : Word) is
      P : constant Palette := (case Theme is when 1 => Night, when 2 => Dawn, when others => Dusk);
   begin
      for Y in Y_Pos loop
         for X in 0 .. 191 loop
            Pixels (Pixel (2 * X, Y, P, Theme = 1)
                    + 2 ** 32 * Pixel (2 * X + 1, Y, P, Theme = 1));
         end loop;
      end loop;
   end Render;
end Scene;
