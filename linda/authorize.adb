with Pages; use Pages;
with Images; use Images;
with Services; use Services;
with Desktop_Ports; use Desktop_Ports;
with Image_Digest;
with Desk_Book;

--  One admission per paired boot. The trusted VZ console supplies the
--  local pairing, fresh session challenges and the desktop's permit.
--  Bind the exact mode and IDs that the coordinator will use.
procedure Authorize (Port : in out Link; Mode : Word; Allowed : out Boolean)
  with SPARK_Mode, Pre => Mode in 0 | 3 .. 5
is
   Input : constant Word := Shared + 18 * 4096;
   Key : array (0 .. 31) of Byte;
   Tag : Desk_Book.Digest := (others => 0);
   Digest : Desk_Book.Digest;
   Used : Natural range 0 .. 256 := 64;
   V, Difference : Word := 0;

   procedure Append (C : Byte) is
   begin
      if Used = 256 then Fail; end if;
      Staging (Used) := C;
      Used := Used + 1;
   end Append;
   procedure Text (S : String) is
   begin
      for C of S loop Append (Character'Pos (C)); end loop;
   end Text;
   procedure Pad (Mask : Byte) is
   begin
      for I in 0 .. 63 loop
         Staging (I) := (if I < 32 then Key (I) xor Mask else Mask);
      end loop;
   end Pad;
   procedure Identity (First : Word) is
      Packed : Word;
   begin
      for I in Word range 0 .. 3 loop
         Packed := Load (Input + (First + I) * 8);
         for J in 1 .. 8 loop
            Append (Byte'Mod (Packed));
            Packed := Packed / 256;
         end loop;
      end loop;
   end Identity;
begin
   for K of Key loop
      Receive (Port, V);
      K := Byte'Mod (V);
   end loop;
   --  RFC 2104 using the existing SPARK SHA-256 and 32-byte keys.
   Pad (16#36#);
   Text ("cadet/worker/1/");
   for I in 1 .. 64 loop
      Receive (Port, V);
      Append (Byte'Mod (V));
   end loop;
   Text ("/permit/");
   Append (48 + Byte (Mode));
   Identity (3);
   if Mode = 5 then Identity (8); end if;
   for K of Tag loop
      for J in 0 .. 7 loop
         Receive (Port, V);
         K := K or V * 2 ** (J * 8);
      end loop;
   end loop;
   Digest := Image_Digest (Staging, Used);
   Pad (16#5C#);
   for I in 0 .. 31 loop
      Staging (64 + I) := Byte'Mod (Digest (I / 8) / 2 ** ((I mod 8) * 8));
   end loop;
   Digest := Image_Digest (Staging, 96);
   for I in Tag'Range loop
      Difference := Difference or (Tag (I) xor Digest (I));
      pragma Loop_Invariant
        ((Difference = 0) = (for all J in 0 .. I => Tag (J) = Digest (J)));
   end loop;
   Allowed := Difference = 0;
   pragma Assert (Allowed = (for all J in Tag'Range => Tag (J) = Digest (J)));
   for I in 0 .. 255 loop Staging (I) := 0; end loop;
end Authorize;
