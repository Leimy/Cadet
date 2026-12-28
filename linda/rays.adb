package body Rays with SPARK_Mode is
   --  Signed Q12 world coordinates. A unit sphere has radius 4096.
   --  Clip distant hits before computing lighting or reflected rays.
   subtype Int is Long_Long_Integer;
   Q : constant := 4096;
   Far : constant := 24 * Q;
   subtype Coord is Int range -32 * Q .. 32 * Q;
   subtype Length is Int range 0 .. Far;
   subtype Level is Int range 0 .. Q;
   type Vec is record X, Y, Z : Coord; end record;
   type Hue is (Ice, Brass, Lagoon);
   type Colour is record Tint : Hue; Power : Level; end record;
   --  Keep the decoded panel within the tile actor's 16 KiB stack.
   type Axis is range -8192 .. 16383 with Size => 16;
   type Ball is record
      X, Y, Z : Axis;
      Radius : Axis range 1 .. 4096;
      Tint : Hue;
   end record;
   function Centre (S : Ball) return Vec is (Int (S.X), Int (S.Y), Int (S.Z));
   type Stage is array (1 .. Max_Objects) of Ball;
   Floor_Id : constant := Max_Objects + 1;
   subtype Surface is Natural range 0 .. Floor_Id;

   function Decode (V : Code) return Ball is
      S : constant Int := V / 3;
      P : constant Int := S / Q;
   begin
      return (Axis (P / 2 ** 28 - 8192), Axis ((P / 2 ** 14) mod 16384),
              Axis (P mod 16384 - 8192), Axis (S mod Q + 1), Hue'Val (V mod 3));
   end Decode;

   function Clip (N : Int) return Coord is
     (Int'Max (Coord'First, Int'Min (Coord'Last, N)));
   function Lit (N : Int) return Level is (Int'Max (0, Int'Min (Q, N)));
   function Minus (A, B : Vec) return Vec is
     ((Clip (A.X - B.X), Clip (A.Y - B.Y), Clip (A.Z - B.Z)));
   function Along (A, D : Vec; T : Coord) return Vec is
     ((Clip (A.X + D.X * T / Q), Clip (A.Y + D.Y * T / Q), Clip (A.Z + D.Z * T / Q)));
   function Dot (A, B : Vec) return Int is (A.X * B.X + A.Y * B.Y + A.Z * B.Z)
     with Post => Dot'Result in -3 * (32 * Q) ** 2 .. 3 * (32 * Q) ** 2;

   function Root (N : Int) return Int
     with Post => Root'Result in 0 .. 262143
   is
      R : Int := 0;
      Bit : Int := 131072;
   begin
      while Bit > 0 loop
         pragma Loop_Invariant (Bit in 1 .. 131072 and R in 0 .. 262144 - 2 * Bit);
         pragma Loop_Variant (Decreases => Bit);
         if (R + Bit) * (R + Bit) <= N then R := R + Bit; end if;
         Bit := Bit / 2;
      end loop;
      return R;
   end Root;

   function Unit (D : Vec) return Vec is
      N : constant Int := Int'Max (1, Root (Dot (D, D)));
   begin
      return (Clip (D.X * Q / N), Clip (D.Y * Q / N), Clip (D.Z * Q / N));
   end Unit;

   function Intersection (O, D : Vec; S : Ball) return Length is
      V : constant Vec := Minus (Centre (S), O);
      T : constant Int := Dot (V, D) / Q;
      Off : Vec;
      Delta_Squared : Int;
   begin
      if T <= 0 or T > Far + Q then return Far; end if;
      Off := Along (V, D, -T);
      Delta_Squared := Int (S.Radius) * Int (S.Radius) - Dot (Off, Off);
      if Delta_Squared <= 0 then return Far; end if;
      declare
         Hit : constant Int := T - Root (Delta_Squared);
      begin
         return (if Hit in 8 .. Far then Hit else Far);
      end;
   end Intersection;

   function Sample (Eye, Direction, Lamp : Vec; Objects : Stage;
                    Count : Object_Count) return Colour is
      O : Vec := Eye;
      D : Vec := Direction;
      Tint : Hue := Ice;
      Gain : Level := Q;
      Total : Level := 0;
      T, Dist : Length;
      Hit : Surface;
      P, N, L, R, To_Light : Vec;
      Diffuse, Shine, Power, Mirror, Glint : Level;
      Floor_Distance : Int;
   begin
      for Bounce in 0 .. 2 loop
         pragma Loop_Invariant (Total <= Q and Gain <= Q);
         T := Far;
         Hit := 0;
         for I in 1 .. Count loop
            Dist := Intersection (O, D, Objects (I));
            if Dist < T then Hit := I; T := Dist; end if;
         end loop;
         if D.Y < 0 then
            Floor_Distance := O.Y * Q / (-D.Y);
            if Floor_Distance in 8 .. T - 1 then
               Hit := Floor_Id;
               T := Floor_Distance;
            end if;
         end if;
         if Hit = 0 then
            --  A dark blue sky and a bright band at the horizon.
            Power := Lit (280 + 2350 * Q / (Q + 13 * abs D.Y));
            Total := Lit (Total + Gain * Power / Q);
            exit;
         end if;
         P := Along (O, D, T);
         if Hit = Floor_Id then
            N := (0, Q, 0);
         else
            N := Unit (Minus (P, Centre (Objects (Hit))));
            if Bounce = 0 or (Bounce = 1 and Gain > Q / 3) then
               Tint := Objects (Hit).Tint;
            end if;
         end if;
         R := Unit (Along (D, N, Clip (-2 * Dot (D, N) / Q)));
         O := Along (P, N, 14);
         To_Light := Minus (Lamp, O);
         L := Unit (To_Light);
         Diffuse := Lit (Dot (L, N) / Q);
         Shine := Lit (Dot (L, R) / Q);
         for I in 1 .. Count loop
            if Hit /= I then
               Dist := Intersection (O, L, Objects (I));
               if Dist < Far and then Dist * Dist < Dot (To_Light, To_Light) then
                  Diffuse := 0;
                  Shine := 0;
                  exit;
               end if;
            end if;
         end loop;
         Glint := Shine;
         for I in 1 .. 6 loop
            pragma Loop_Invariant (Glint <= Q);
            Glint := Glint * Glint / Q;
         end loop;
         if Hit = Floor_Id then
            declare
               A : constant Int := (P.X + 40 * Q) mod (4 * Q);
               B : constant Int := (P.Z + 40 * Q) mod (4 * Q);
               Tile : constant Int := (if A mod (2 * Q) < 48 or B mod (2 * Q) < 48 then 450
                                        elsif (A < 2 * Q) = (B < 2 * Q) then 1800 else 920);
            begin
               Power := Lit (150 + Tile * Diffuse / Q + Glint / 2);
               Mirror := Lit (1000 + 1600 * (Q - abs D.Y) / Q);
            end;
         else
            Mirror := (if Objects (Hit).Tint = Ice then 3050 else 1320);
            Power := Lit (200 + 2550 * Diffuse / Q + 2 * Glint +
                          650 * (Q - Lit (-Dot (D, N) / Q)) / Q);
         end if;
         Total := Lit (Total + Gain * Power / Q);
         Gain := Gain * Mirror / Q;
         D := R;
      end loop;
      return (Tint, Total);
   end Sample;

   function Pixel (X, Y : Natural; Light : Light_Position; Camera : Camera_Distance;
                   Objects : Stage; Count : Object_Count)
                   return Tiles.Word
     with Pre => X < 320 and Y < 480, Post => Tiles.Word'Pos (Pixel'Result) <= 61
   is
      --  Bound work per tile as the linear intersection list grows.
      Side : constant Positive := (if Count <= 5 then 16 elsif Count <= 20 then 8 else 4);
      Step : constant Int := 16 / Int (Side);
      Eye : constant Vec := (0, 11000, (-Int (Camera)) * Q);
      C : Colour;
      Total : Int := 0;
      Votes : array (Hue) of Natural := (others => 0);
      Tint : Hue := Ice;
      Dx, Dy : Int;
      Ray, Lamp : Vec;
   begin
      --  Stratified camera and area-light samples. No mutable RNG state.
      for I in 0 .. Side * Side - 1 loop
         pragma Loop_Invariant (Total in 0 .. Int (I) * Q);
         pragma Loop_Invariant (for all H in Hue => Votes (H) <= I);
         Dx := (Int (X) - 160) * 16 + Int (I mod Side) * Step + Step / 2;
         Dy := (240 - Int (Y)) * 16 - Int (I / Side) * Step - Step / 2;
         Ray := Unit ((Dx, Dy - 1360, 8600 + Dy * 680 / 4300));
         Lamp := ((Int (Light) - 6) * Q + (Int ((I * 103) mod 256) - 128) * 26,
                  6 * Q, (-3 * Q) + (Int ((I * 47) mod 256) - 128) * 26);
         C := Sample (Eye, Ray, Lamp, Objects, Count);
         Total := Total + C.Power;
         Votes (C.Tint) := Votes (C.Tint) + 1;
      end loop;
      for H in Hue loop
         if Votes (H) > Votes (Tint) then Tint := H; end if;
      end loop;
      declare
         --  Ordered dithering makes smooth gradients with 62 indexed colours.
         Value : constant Level := Total / Int (Side * Side);
         Seed : constant Int := (Int (X) * 4398 + Int (Y) * 383) mod 65536;
         Bias : constant Int := ((Seed * 54254) / 16384) mod Q;
         Base : constant Int := (case Tint is when Ice => 0, when Brass => 22, when Lagoon => 42);
         Last : constant Int := (if Tint = Ice then 21 else 19);
      begin
         return Tiles.Word (Base + (Value * Last + Bias) / Q);
      end;
   end Pixel;

   procedure Paint (Index : Tiles.Stripe; Light : Light_Position;
                    Camera : Camera_Distance; Codes : Object_List;
                    Count : Object_Count; Pixels : out Tiles.Rectangle)
   is
      use type Tiles.Word;
      V : Tiles.Word;
      P : Natural;
      Objects : Stage;
   begin
      for I in Objects'Range loop
         Objects (I) := Decode (Codes (I));
      end loop;
      Pixels := (others => 0);
      for K in Pixels'Range loop
         V := 0;
         for J in reverse 0 .. 9 loop
            P := 10 * K + J;
            V := V * 64 + Pixel ((Index mod 10) * 32 + P mod 32,
                                 (Index / 20) * 40 + P / 32, Light, Camera, Objects, Count);
         end loop;
         Pixels (K) := V;
         pragma Loop_Invariant (for all I in Pixels'First .. K => Pixels (I) < 2 ** 60);
      end loop;
   end Paint;
end Rays;
