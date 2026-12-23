with Canvas; use Canvas;
-- A frame carries a read-only directory of named, sampled values.
-- There is no actor selector in the client interface.
package Space_Station with SPARK_Mode is
   type Summary is array (1 .. 4) of Word;
   function Explain (Text : String) return Summary
     with Pre => Text'Length in 1 .. 32;
   type Binding is record
      Name, Unit, Value : Word;
      Purpose : Summary;
   end record;
   Missing : constant Binding := (0, 0, 0, (others => 0));
   type Directory is array (1 .. 2) of Binding;
   function Key (Name : String) return Word
     with Pre => Name'Length in 1 .. 8;
   function Find (D : Directory; Name : Word) return Binding
     with Post => (if Name = 0 then Find'Result = Missing
                   elsif Name = D (1).Name then Find'Result = D (1)
                   elsif Name = D (2).Name then Find'Result = D (2)
                   else Find'Result = Missing);
   function Read (D : Directory; Name : String) return Word
     with Pre => Name'Length in 1 .. 8;

   -- The same wire format is used for paint and inspection. Publish
   -- the ticket last. Do not reuse a page until that ticket returns.
   Query : constant Word := 1024;
   Bytes : constant Word := 112;  -- two bindings, each seven words
   procedure Write (Address : Word; D : Directory)
     with Global => (In_Out => Memory);

   type Client is private;
   procedure Start (C : out Client) with Global => (Input => Memory);
   procedure Next_Frame (C : in out Client; D : out Directory; Ticket : out Word)
     with Global => (In_Out => Memory);
private
   type Client is record
      Generation, Painted, Answered : Word;
   end record;
end Space_Station;
