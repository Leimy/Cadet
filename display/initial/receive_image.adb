with Images;
with Services; use Services;
with Desktop_Ports; use Desktop_Ports;
with Pages; use Pages;
procedure Receive_Image (Port : in out Link; Size : Word; PC : out Word)
  with SPARK_Mode is
   Source : Images.Buffer with Import, External_Name => "elf_file";
   --  The wire encodes each run of zeros as zero followed by its length.
   --  Validate a replacement before touching a previous execution's record.
   procedure Receive_Bytes (Size : Word) is
      Pos : Word := 0;
      V, N : Word;
   begin
      if Size not in 1 .. 65536 then Fail; end if;
      while Pos < Size loop
         Receive (Port, V);
         N := 1;
         if V = 0 then Receive (Port, N); end if;
         if N not in 1 .. Size - Pos then Fail; end if;
         for K in Word range 0 .. N - 1 loop
            Source (Natural (Pos + K)) := Images.Byte'Mod (V);
         end loop;
         Pos := Pos + N;
      end loop;
   end Receive_Bytes;

begin
   Receive_Bytes (Size);
   Images.Decode (Source, Size, Staging, PC);
end Receive_Image;
