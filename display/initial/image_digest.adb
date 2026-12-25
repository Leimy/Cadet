with Images;
with Desk_Book;
with Pages; use Pages;
--  SHA-256 of the complete ELF for the existing ledger receipt format.
--  Images are bounded, so the high half of the encoded bit length is zero.
function Image_Digest (File : Images.Buffer; Size : Natural) return Desk_Book.Digest
  with SPARK_Mode, Global => null, Pre => Size <= File'Length
is
   type U is mod 2 ** 32;
   type State is array (0 .. 7) of U;
   H : State := (16#6a09e667#, 16#bb67ae85#, 16#3c6ef372#, 16#a54ff53a#,
                 16#510e527f#, 16#9b05688c#, 16#1f83d9ab#, 16#5be0cd19#);
   type Schedule is array (0 .. 63) of U;
   K : constant Schedule :=
     (16#428a2f98#, 16#71374491#, 16#b5c0fbcf#, 16#e9b5dba5#,
      16#3956c25b#, 16#59f111f1#, 16#923f82a4#, 16#ab1c5ed5#,
      16#d807aa98#, 16#12835b01#, 16#243185be#, 16#550c7dc3#,
      16#72be5d74#, 16#80deb1fe#, 16#9bdc06a7#, 16#c19bf174#,
      16#e49b69c1#, 16#efbe4786#, 16#0fc19dc6#, 16#240ca1cc#,
      16#2de92c6f#, 16#4a7484aa#, 16#5cb0a9dc#, 16#76f988da#,
      16#983e5152#, 16#a831c66d#, 16#b00327c8#, 16#bf597fc7#,
      16#c6e00bf3#, 16#d5a79147#, 16#06ca6351#, 16#14292967#,
      16#27b70a85#, 16#2e1b2138#, 16#4d2c6dfc#, 16#53380d13#,
      16#650a7354#, 16#766a0abb#, 16#81c2c92e#, 16#92722c85#,
      16#a2bfe8a1#, 16#a81a664b#, 16#c24b8b70#, 16#c76c51a3#,
      16#d192e819#, 16#d6990624#, 16#f40e3585#, 16#106aa070#,
      16#19a4c116#, 16#1e376c08#, 16#2748774c#, 16#34b0bcb5#,
      16#391c0cb3#, 16#4ed8aa4a#, 16#5b9cca4f#, 16#682e6ff3#,
      16#748f82ee#, 16#78a5636f#, 16#84c87814#, 16#8cc70208#,
      16#90befffa#, 16#a4506ceb#, 16#bef9a3f7#, 16#c67178f2#);
   subtype Distance is Positive range 1 .. 31;
   function R (X : U; N : Distance) return U is
     (X / 2 ** N or X * 2 ** (32 - N));
   Last : constant Natural := (Size + 8) / 64;
   W : Schedule;
   V : State;
   P : Natural;
   X, Y, T, S : U;
   Result : Desk_Book.Digest := (others => 0);
begin
   for B in 0 .. Last loop
      W := (others => 0);
      for I in 0 .. 63 loop
         P := B * 64 + I;
         W (I / 4) := W (I / 4) * 256 +
           (if P < Size then U (File (P)) elsif P = Size then 128 else 0);
      end loop;
      if B = Last then W (15) := U (Size * 8); end if;
      for I in 16 .. 63 loop
         X := W (I - 15);
         Y := W (I - 2);
         W (I) := W (I - 16) + (R (X, 7) xor R (X, 18) xor X / 8)
           + W (I - 7) + (R (Y, 17) xor R (Y, 19) xor Y / 1024);
      end loop;
      V := H;
      for I in W'Range loop
         X := V (0);
         Y := V (4);
         T := V (7) + (R (Y, 6) xor R (Y, 11) xor R (Y, 25))
           + ((Y and V (5)) xor ((not Y) and V (6))) + K (I) + W (I);
         S := (R (X, 2) xor R (X, 13) xor R (X, 22))
           + ((X and V (1)) xor (X and V (2)) xor (V (1) and V (2)));
         V := (T + S, X, V (1), V (2), V (3) + T, Y, V (5), V (6));
      end loop;
      for I in H'Range loop H (I) := H (I) + V (I); end loop;
   end loop;
   for I in 0 .. 31 loop
      Result (I / 8) := Result (I / 8) or
        (Word (H (I / 4)) / 2 ** (8 * (3 - I mod 4)) mod 256) * 2 ** (8 * (I mod 8));
   end loop;
   return Result;
end Image_Digest;
