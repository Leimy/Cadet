package body Tiles with SPARK_Mode is
   --  The integer-only actor ABI does not require floating-point context.
   --  26 fractional bits. Ada division rounds toward zero.
   subtype Number is Long_Long_Integer;
   Scale : constant Number := 2 ** 26;
   subtype Axis is Number range -2 * Scale .. 2 * Scale;
   subtype Step is Natural range 0 .. 600;
   subtype Tile is Natural range 0 .. 5;
   Width : constant := 1920;
   Rows  : constant := 240;
   subtype Sum is Natural range 0 .. Width * Rows * Step'Last;

   function Escape (A, B : Axis) return Step is
      X, Y : Axis := 0;
      U, V, XX, YY : Number;
   begin
      for I in 0 .. Step'Last - 1 loop
         XX := X * X;
         YY := Y * Y;
         if XX + YY > 4 * Scale * Scale then return I; end if;
         U := (XX - YY) / Scale + A;
         V := (2 * X * Y) / Scale + B;
         if U not in Axis or V not in Axis then return I + 1; end if;
         X := U;
         Y := V;
      end loop;
      return Step'Last;
   end Escape;

   function Compute (Index : Tile) return Sum is
      Total : Sum := 0;
      B : Axis;
   begin
      for J in 0 .. Rows - 1 loop
         pragma Loop_Invariant (Total <= J * Width * Step'Last);
         B := Number (6 * J + Index) * Scale / 720 - Scale;
         for I in 0 .. Width - 1 loop
            pragma Loop_Invariant (Total <= (J * Width + I) * Step'Last);
            Total := Total + Escape (Number (I) * Scale / 720 - 2 * Scale, B);
         end loop;
      end loop;
      return Total;
   end Compute;

   --  Interleave the rows of the 7680 x 5760 raster across 240 jobs.
   function Render (Index : Stripe) return Checksum is
      Total : Checksum := 0;
      B : Axis;
   begin
      for J in 0 .. 23 loop
         pragma Loop_Invariant (Total <= J * 7680 * Step'Last);
         B := Number (240 * J + Index) * Scale / 2880 - Scale;
         for I in 0 .. 7679 loop
            pragma Loop_Invariant (Total <= (J * 7680 + I) * Step'Last);
            Total := Total + Escape (Number (I) * Scale / 2880 - 2 * Scale, B);
         end loop;
      end loop;
      return Total;
   end Render;

   procedure Complete (Data : in out Packet; Length : Word; Used : out Word) is
      Marker : constant String := " sresult_i";
      N, Last : Natural;
      Value : Sum;
      Powers : constant array (1 .. 9) of Positive :=
        (100_000_000, 10_000_000, 1_000_000, 100_000, 10_000, 1_000, 100, 10, 1);
   begin
      Used := Length;
      if Length not in 90 .. Data'Length - 11 then return; end if;
      N := Natural (Length);
      if String (Data (38 .. 44)) /= "ticket " or else
        String (Data (78 .. 84)) /= "finish " or else
        String (Data (N - Marker'Length .. N - 1)) /= Marker or else
        Data (N) not in '0' .. '5' then return; end if;
      Value := Compute (Character'Pos (Data (N)) - Character'Pos ('0'));
      Data (N + 1) := '_';
      Data (N + 2) := 'i';
      Last := N + 2;
      for K in 1 .. 9 loop
         pragma Loop_Invariant (Last in N + 2 .. N + 1 + K);
         pragma Loop_Invariant
           (for all I in 1 .. N => Data (I) = Data'Loop_Entry (I));
         if Value >= Powers (K) or K = 9 then
            Last := Last + 1;
            Data (Last) := Character'Val (Character'Pos ('0') + Value / Powers (K) mod 10);
         end if;
      end loop;
      Used := Word (Last);
   end Complete;
end Tiles;
