with Images;
with Image_Digest;
with Desktop_Ports; use Desktop_Ports;
with Disk_Service;
with Desk_Book;
package body Space_Loader with SPARK_Mode is
   Source : Images.Buffer with Import, External_Name => "elf_file";
   Collection : constant Disk_Service.Endpoint := Disk_Service.Collection;

   procedure Fetch (Port : in out Link; Slot : Word; Fresh, Vacant : Boolean;
                    Accepted : in out Choice; PC : out Word) is
      Request : constant Word := Disk_Service.Input (Collection);
      Reply : constant Word := Disk_Service.Output (Collection);
      Candidate : Choice := Accepted;
      Reason, Size, N, Value, Octet : Word;
      Pos : Word := 0;

      procedure Run (Op : Word) is
      begin
         Store (Request + 8, Op);
         Store (Request + 4088, 0);
         Disk_Service.Run (Collection);
      end Run;
   begin
      PC := 0;
      --  Actor name and the renderer's three occupied surfaces.
      for I in Word range 0 .. 23 loop
         Value := 0;
         for J in 0 .. 7 loop
            Receive (Port, Octet);
            Value := Value or Octet * 2 ** (8 * J);
         end loop;
         Store (Request + 40 + 8 * I, Value);
      end loop;
      if Fresh then
         Run (8);
      else
         --  A restart pins the last accepted object even after a rebind.
         Store (Request + 232, Accepted (13));
         Store (Request + 240, Accepted (14));
         Run (10);
      end if;
      Reason := Load (Reply + 8);
      Size := Load (Reply + 16);
      N := Load (Reply + 24);
      if Reason = 0 and Vacant then
         if N /= 120 or Size not in 1 .. 65536 then Fail; end if;
         for I in Candidate'Range loop
            if Fresh or I in 7 .. 12 then
               Candidate (I) := Load (Reply + 32 + 8 * Word (I));
            end if;
         end loop;
         if Candidate (0) > 3 then Fail; end if;
         while Pos < Size loop
            pragma Loop_Invariant (Pos < Size);
            Store (Request + 24, Pos);
            Run (9);
            Value := Load (Reply + 8);
            N := Load (Reply + 24);
            if Value /= 0 or N /= Word'Min (3968, Size - Pos) then Fail; end if;
            for I in Word range 0 .. (N - 1) / 8 loop
               Value := Load (Reply + 32 + I * 8);
               for J in Word range 0 .. 7 loop
                  exit when 8 * I + J >= N;
                  Source (Natural (Pos + 8 * I + J)) := Images.Byte'Mod (Value);
                  Value := Value / 256;
               end loop;
            end loop;
            Pos := Pos + N;
         end loop;
         Images.Decode (Source, Size, Staging, PC);
         if PC /= 0 then
            Desk_Book.Pin (Slot, Image_Digest (Source, Natural (Size)));
            if Fresh then Accepted := Candidate; end if;
         end if;
      end if;
      Send (Port, Reason);
      for V of Candidate loop
         Send (Port, (if PC = 0 then 0 else V));
      end loop;
   end Fetch;
end Space_Loader;
