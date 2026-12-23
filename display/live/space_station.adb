package body Space_Station with SPARK_Mode is
   function Key (Name : String) return Word is
      Result : Word := 0;
   begin
      for I in reverse Name'Range loop
         Result := Result * 256 + Character'Pos (Name (I));
      end loop;
      return Result;
   end Key;

   function Explain (Text : String) return Summary is
      Result : Summary := (others => 0);
      K : Positive;
   begin
      for I in reverse Text'Range loop
         K := 1 + (I - Text'First) / 8;
         Result (K) := Result (K) * 256 + Character'Pos (Text (I));
      end loop;
      return Result;
   end Explain;

   function Find (D : Directory; Name : Word) return Binding is
   begin
      if Name /= 0 then
         for Item of D loop
            if Name = Item.Name then
               return Item;
            end if;
         end loop;
      end if;
      return Missing;
   end Find;

   function Read (D : Directory; Name : String) return Word is
     (Find (D, Key (Name)).Value);

   procedure Write (Address : Word; D : Directory) is
      A : Word := Address;
   begin
      for Item of D loop
         Store (A, Item.Name);
         Store (A + 8, Item.Unit);
         Store (A + 16, Item.Value);
         A := A + 24;
         for Chunk of Item.Purpose loop
            Store (A, Chunk);
            A := A + 8;
         end loop;
      end loop;
   end Write;

   procedure Fetch (Address : Word; D : out Directory)
     with Global => (Input => Memory) is
      A : Word := Address;
   begin
      for I in D'Range loop
         declare
            Item : Binding;
         begin
            Item.Name := Load (A);
            Item.Unit := Load (A + 8);
            Item.Value := Load (A + 16);
            A := A + 24;
            for J in Summary'Range loop
               Item.Purpose (J) := Load (A);
               A := A + 8;
            end loop;
            D (I) := Item;
         end;
      end loop;
   end Fetch;

   procedure Start (C : out Client) is
      Stamp : Word;
   begin
      Stamp := Load (Startup_Ticket);
      C.Generation := Stamp / Span;
      C.Painted := C.Generation * Span;
      C.Answered := C.Painted;
   end Start;

   procedure Next_Frame (C : in out Client; D : out Directory; Ticket : out Word) is
      Id, Name : Word;
      Local : Directory;
   begin
      loop
         Id := Load (Input + Query);
         if Id / Span = C.Generation and then Id > C.Answered then
            Name := Load (Input + Query + 8);
            Fetch (Input + Query + 16, Local);
            -- A zero key enumerates. Return exactly the same empty
            -- record for an absent name and one bound only elsewhere.
            if Name /= 0 then
               Local (1) := Find (Local, Name);
               Local (2) := Missing;
            end if;
            Write (Output + Query + 8, Local);
            Store (Output + Query, Id);
            C.Answered := Id;
         end if;
         Ticket := Load (Input);
         if Ticket / Span = C.Generation and then Ticket > C.Painted then
            Fetch (Input + 8, D);
            C.Painted := Ticket;
            return;
         end if;
         Sleep;
      end loop;
   end Next_Frame;
end Space_Station;
