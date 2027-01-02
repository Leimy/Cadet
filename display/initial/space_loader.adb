with Images;
with Image_Digest;
with Desktop_Ports; use Desktop_Ports;
with Disk_Service;
with Desk_Book;
package body Space_Loader with SPARK_Mode is
   Source : Images.Buffer with Import, External_Name => "elf_file";
   Collection : constant Disk_Service.Endpoint := Disk_Service.Collection;

   type Entry_Bytes is array (0 .. 20479) of Images.Byte;
   Entries : Entry_Bytes with Import, External_Name => "bootstrap_entries";
   function Request return Word is (Disk_Service.Input (Collection));
   function Reply return Word is (Disk_Service.Output (Collection));
   Occupied : array (1 .. 3) of Desk_Book.Label := (others => (others => 0));

   procedure Storage_Entry (Ledger : Boolean; PC : out Word) is
      Offset : constant Natural := (if Ledger then 0 else 10240);
   begin
      for I in 0 .. 10239 loop Source (I) := Entries (Offset + I); end loop;
      Images.Decode (Source, 10240, Staging, PC);
   end Storage_Entry;

   procedure Run (Op : Word) is
   begin
      Store (Request + 8, Op);
      Store (Request + 4088, 0);
      Disk_Service.Run (Collection);
   end Run;

   procedure Copy_Object (Size : Word; Immutable : Boolean := False)
     with Pre => Size in 1 .. 65536
   is
      Pos : Word := 0;
      Value, N : Word;
   begin
      while Pos < Size loop
         pragma Loop_Invariant (Pos < Size);
         Store (Request + 24, Pos);
         if Immutable then Disk_Service.Run (Collection); else Run (9); end if;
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
   end Copy_Object;

   procedure Replacement (Name_Low, Name_High, Size : Word) is
      function Field (Offset : Natural) return Word
        with Pre => Offset <= 224
      is
         Result : Word := 0;
      begin
         for I in reverse 0 .. 7 loop
            Result := Result * 256 + Word (Source (Offset + I));
         end loop;
         return Result;
      end Field;

      procedure Segment (Header, Destination, Limit : Natural; Flags : Word)
        with Pre => Header in 64 | 120 | 176 and Destination < Limit and Limit <= 65536
      is
         Offset : constant Word := Field (Header + 8);
         Address : constant Word := 16#7008_0000# + Word (Destination);
         Count : constant Word := Field (Header + 32);
      begin
         if Field (Header) /= Flags * 2 ** 32 + 1
           or Field (Header + 16) /= Address or Field (Header + 24) /= Address
           or Count not in 1 .. Word (Limit - Destination)
           or Offset > 65536 or Size > 65536 or Offset + Count > Size
         then Fail; end if;
         for I in 0 .. Natural (Count) - 1 loop
            Staging (Destination + I) := Source (Natural (Offset) + I);
         end loop;
      end Segment;
   begin
      if Size not in 232 .. 65536 then Fail; end if;
      --  READ_ITEM, revision one. Unlike journals, objects cannot be updated.
      Store (Request + 8, 2);
      Store (Request + 16, 1);
      Store (Request + 32, 0);
      Store (Request + 40, Name_Low);
      Store (Request + 48, Name_High);
      for I in Word range 7 .. 10 loop Store (Request + 8 * I, 0); end loop;
      Store (Request + 4088, 80);
      Copy_Object (Size, True);
      if Field (0) /= 16#0001_0102_464C_457F# or Field (16) /= 16#1_00B7_0002#
        or Field (24) /= 16#7008_0000# or Field (32) /= 64
        or Field (48) / 2 ** 48 /= 56 or Field (56) mod 65536 /= 3
      then Fail; end if;
      Staging := (others => 0);
      Segment (64, 0, 16#6000#, 5);
      Segment (120, 16#6000#, 16#8000#, 5);
      Segment (176, 16#8000#, 65536, 6);
   end Replacement;

   procedure Stage (Slot, Size : Word; PC : out Word; Preview : Boolean := False)
     with Pre => Slot <= 7 and Size in 1 .. 65536
   is
      Address : Word;
   begin
      Copy_Object (Size);
      Images.Decode (Source, Size, Staging, Address);
      PC := Address;
      if Address /= 0 and not Preview then
         Desk_Book.Pin (Slot, Image_Digest (Source, Natural (Size)));
      end if;
   end Stage;

   procedure Inspect (Preview : Boolean; Slot : Word; Selected : out Choice;
                      Name : out Desk_Book.Label; Owner : out Boolean; Reason, PC : out Word)
     with Pre => Slot <= 7,
          Post => (if PC /= 0 then Reason = 0 and Selected (0) <= 3)
   is
      Size, N, Allowed : Word;
   begin
      PC := 0;
      Selected := Blank;
      Owner := False;
      Name := (others => 0);
      Store (Request + 16, Slot);
      for I in Occupied'Range loop
         for J in Name'Range loop
            Store (Request + 88 + 48 * Word (I - 1) + 8 * Word (J), Occupied (I) (J));
         end loop;
      end loop;
      Run (11);
      Reason := Load (Reply + 8);
      if Reason /= 0 then return; end if;
      Size := Load (Reply + 16);
      N := Load (Reply + 24);
      if N /= 176 or Size not in 1 .. 65536 then Fail; end if;
      for I in Selected'Range loop Selected (I) := Load (Reply + 32 + 8 * Word (I)); end loop;
      for I in Name'Range loop Name (I) := Load (Reply + 152 + 8 * Word (I)); end loop;
      Allowed := Load (Reply + 200);
      Owner := Slot = 0 and Allowed = 1;
      if Selected (0) > 3 then Fail; end if;
      Stage (Slot, Size, PC, Preview);
      if PC = 0 then
         Reason := 13;
      elsif Slot in 1 .. 3 then
         for I in Name'Range loop Occupied (Natural (Slot)) (I) := Selected (I + 7); end loop;
      end if;
   end Inspect;

   procedure Boot (Slot : Word; Selected : out Choice; Name : out Desk_Book.Label;
                   Owner : out Boolean; Reason, PC : out Word) is
   begin
      Inspect (False, Slot, Selected, Name, Owner, Reason, PC);
   end Boot;

   procedure Select_Plan is
      Selected : Choice;
      Name : Desk_Book.Label;
      Owner : Boolean;
      Status, Reason, PC : Word;
   begin
      Run (12);
      Status := Load (Reply + 8);
      if Status = 1 then return; end if;
      if Status /= 0 then Fail; end if;
      --  The collection has durably consumed the ticket. Check drawing
      --  channels together, including conflicts with an earlier surface.
      --  System roles are fixed. No external edits can arrive during boot.
      for Slot in Word range 1 .. 3 loop
         Inspect (True, Slot, Selected, Name, Owner, Reason, PC);
         if Trial_Error (Reason, PC) then
            Store (Request + 16, Reason);
            Run (13);
            Status := Load (Reply + 8);
            if Status /= 0 then Fail; end if;
            exit;
         end if;
      end loop;
      Occupied := (others => (others => 0));
   end Select_Plan;

   procedure Fetch (Port : in out Link; Slot : Word; Fresh, Vacant : Boolean;
                    Accepted : in out Choice; PC : out Word) is
      Candidate : Choice := Accepted;
      Reason, Size, N, Value, Octet : Word;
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
         Stage (Slot, Size, PC);
         if PC /= 0 and Fresh then Accepted := Candidate; end if;
      end if;
      Send (Port, Reason);
      for V of Candidate loop
         Send (Port, (if PC = 0 then 0 else V));
      end loop;
   end Fetch;
end Space_Loader;
