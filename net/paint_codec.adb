package body Paint_Codec with SPARK_Mode is
   --  Palette codes 0..61. Extra digits are legal only on the wire.
   Alphabet : constant String :=
     "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_-";
   function Number (C : Character) return Natural is
     (case C is
         when '0' .. '9' => Character'Pos (C) - 48,
         when 'A' .. 'Z' => Character'Pos (C) - 55,
         when 'a' .. 'z' => Character'Pos (C) - 61,
         when '_' => 62, when '-' => 63, when others => 64);

   --  Low bit first. Equal, +1, -1, or a six-bit literal. These small
   --  changes are frequent on dithered surfaces even without long runs.
   procedure Pack (Pixels : Block; Data : out Block; Length : out Word) is
      Previous : Integer range 0 .. 61 := 0;
      Value : Natural;
      Hold, Code : Word := 0;
      Bits : Natural range 0 .. 14 := 0;
      Width : Positive range 1 .. 9;
      Last : Positive range Block'Range := 1;
   begin
      Length := 0;
      Data := (others => '-');
      for P of Pixels loop
         pragma Loop_Invariant (Bits < 6);
         Value := Number (P);
         if Value > 61 then return;
         elsif Value = Previous then Code := 0; Width := 1;
         elsif Value = Previous + 1 then Code := 1; Width := 2;
         elsif Value = Previous - 1 then Code := 3; Width := 3;
         else Code := 7 + 8 * Word (Value); Width := 9;
         end if;
         Previous := Value;
         Hold := Hold or Code * 2 ** Bits;
         Bits := Bits + Width;
         while Bits >= 6 loop
            pragma Loop_Variant (Decreases => Bits);
            if Last = Block'Last then return; end if;
            Last := Last + 1;
            Data (Last) := Alphabet (1 + Natural (Hold mod 64));
            Bits := Bits - 6;
            Hold := Hold / 64;
         end loop;
      end loop;
      if Bits > 0 then
         if Last = Block'Last then return; end if;
         Last := Last + 1;
         Data (Last) := Alphabet (1 + Natural (Hold mod 64));
      end if;
      Length := Word (Last);
   end Pack;

   procedure Unpack (Data : Block; Length : Word; Pixels : out Block; Valid : out Word) is
      Last : Positive range Block'Range := 1;
      Value : Integer range -1 .. 62 := 0;
      Digit : Natural;
      Hold : Word := 0;
      Bits : Natural range 0 .. 14 := 0;
      Width : Positive range 1 .. 9;
   begin
      Valid := 0;
      Pixels := (others => '0');
      if Length not in 2 .. Block'Length or Data (1) /= '-' then return; end if;
      for I in Pixels'Range loop
         pragma Loop_Invariant (Value in 0 .. 61);
         --  Read ahead at most two digits. A short final prefix is
         --  checked against the remaining bit count before acceptance.
         while Bits < 9 and then Word (Last) < Length loop
            pragma Loop_Variant (Increases => Bits);
            if Last = Block'Last then return; end if;
            Last := Last + 1;
            Digit := Number (Data (Last));
            if Digit > 63 then return; end if;
            Hold := Hold or Word (Digit) * 2 ** Bits;
            Bits := Bits + 6;
         end loop;
         if Hold mod 2 = 0 then Width := 1;
         elsif Hold mod 4 = 1 then Value := Value + 1; Width := 2;
         elsif Hold mod 8 = 3 then Value := Value - 1; Width := 3;
         else
            Digit := Natural ((Hold / 8) mod 64);
            if Digit > 61 then return; end if;
            Value := Digit;
            Width := 9;
         end if;
         if Bits < Width or Value not in 0 .. 61 then return; end if;
         Hold := Hold / 2 ** Width;
         Bits := Bits - Width;
         Pixels (I) := Alphabet (1 + Value);
      end loop;
      if Word (Last) = Length and Bits < 6 and Hold = 0 then Valid := 1; end if;
   end Unpack;
end Paint_Codec;
