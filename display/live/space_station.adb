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

   procedure Write_Item (Address : Word; Item : Binding) is
   begin
      Store (Address, Item.Name);
      Store (Address + 8, Item.Unit);
      Store (Address + 16, Item.Value);
      for J in Summary'Range loop
         Store (Address + 16 + Word (J)*8, Item.Purpose (J));
      end loop;
   end Write_Item;

   procedure Fetch_Item (Address : Word; Item : out Binding) is
   begin
      Item.Name := Load (Address);
      Item.Unit := Load (Address + 8);
      Item.Value := Load (Address + 16);
      for J in Summary'Range loop
         Item.Purpose (J) := Load (Address + 16 + Word (J)*8);
      end loop;
   end Fetch_Item;

   procedure Write (Address : Word; D : Directory) is
   begin
      Write_Item (Address, D (1));
      Write_Item (Address + Bytes/2, D (2));
   end Write;

   procedure Fetch (Address : Word; D : out Directory)
     with Global => (Input => Memory) is
      First, Second : Binding;
   begin
      Fetch_Item (Address, First);
      Fetch_Item (Address + Bytes/2, Second);
      D := (First, Second);
   end Fetch;

   procedure Offer (C : Client; Name, Unit, Purpose : String) is
   begin
      Write_Item (Output + Description + 8, (Key (Name), Key (Unit), 0, Explain (Purpose)));
      Store (Output + Description, C.Generation * Span + 1);
      Signal (0);
   end Offer;

   procedure Emit (Ticket, Value : Word) is
   begin
      Store (Output + Observation + 8, Value);
      Store (Output + Observation, Ticket);
   end Emit;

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
