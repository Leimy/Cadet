with Pages; use Pages;
with Desktop_Ports; use Desktop_Ports;

--  Native EL0 replay actor. The only interfaces are the two policy pages.
--  The journal owns the child disk, the parent owns all ticket decisions.
procedure Reconcile with SPARK_Mode is
   procedure Wait with Import, Convention => C, External_Name => "cadet_wait",
     Global => (In_Out => Environment), Always_Terminates => False;
   procedure Halt (Code : Word) with Import, Convention => C,
     External_Name => "cadet_reply", No_Return, Global => (In_Out => Environment);

   subtype Slot is Word range 0 .. 511;
   function Get (I : Slot) return Word with Volatile_Function is
      V : constant Word := Load (16#400B_3000# + I * 8);
   begin
      return V;
   end Get;
   procedure Put (I : Slot; V : Word) is
   begin
      Store (16#400B_2000# + I * 8, V);
   end Put;

   procedure Reject (Code : Word) with No_Return is
   begin
      Put (244, Code);
      Halt (Code);
   end Reject;

   Serial : Word := 0;
   procedure Post (Op, N : Word) is
      Ack : Word;
   begin
      Put (1, Op);
      Put (2, N);
      Serial := Serial + 1;
      Put (0, Serial);
      loop
         Wait;
         Ack := Get (0);
         exit when Ack = Serial;
      end loop;
   end Post;

   MTU : constant := 1472;
   type Buffer is record
      Data : String (1 .. MTU) := (others => ' ');
      Last : Natural range 0 .. MTU := 0;
   end record;
   procedure Add (B : in out Buffer; C : Character) is
   begin
      if B.Last = MTU then Reject (101); end if;
      B.Last := B.Last + 1;
      B.Data (B.Last) := C;
   end Add;
   procedure Add (B : in out Buffer; S : String) is
   begin
      for C of S loop Add (B, C); end loop;
   end Add;
   procedure Number (B : in out Buffer; V : Word) is
      N : Word := V;
      S : String (1 .. 20) := (others => '0');
   begin
      for I in reverse S'Range loop
         S (I) := Character'Val (48 + N mod 10);
         N := N / 10;
         if N = 0 then Add (B, S (I .. 20)); return; end if;
      end loop;
      Reject (102);
   end Number;

   procedure Read_Bytes (First : Word; S : out String)
     with Pre => First <= 32 and S'Length <= MTU
   is
      V : Word := 0;
      Index : Natural := 0;
   begin
      for I in S'Range loop
         pragma Loop_Invariant (Index = I - S'First);
         if Index mod 8 = 0 then V := Get (First + Word (Index / 8)); end if;
         S (I) := Character'Val (V mod 256);
         V := V / 256;
         Index := Index + 1;
      end loop;
   end Read_Bytes;

   Parent, Child : String (1 .. 32);
   Peer : Boolean;
   Request, Reply : Buffer;
   Tag : constant := 37;
   procedure Start (Verb : String) is
   begin
      Request.Last := 0;
      Add (Request, "CS1 00000000000000000000000000000000 ");
      Add (Request, Verb);
      Add (Request, Parent);
   end Start;
   procedure Exchange is
      Hex : constant String := "0123456789abcdef";
      Id : Word := Serial + 1;
      V, Scale, N : Word;
   begin
      for I in reverse 5 .. 36 loop
         Request.Data (I) := Hex (1 + Natural (Id mod 16));
         Id := Id / 16;
      end loop;
      V := 0;
      Scale := 1;
      for I in 1 .. Request.Last loop
         V := V + Character'Pos (Request.Data (I)) * Scale;
         Scale := Scale * 256;
         if I mod 8 = 0 or I = Request.Last then
            Put (3 + Word ((I - 1) / 8), V);
            V := 0;
            Scale := 1;
         end if;
      end loop;
      Post (2, Word (Request.Last));
      N := Get (2);
      if N not in Tag + 1 .. MTU then Reject (103); end if;
      Reply.Last := Natural (N);
      Read_Bytes (3, Reply.Data (1 .. Reply.Last));
      for I in 1 .. Tag loop
         if Reply.Data (I) /= Request.Data (I) then Reject (104); end if;
      end loop;
   end Exchange;

   --  Match only complete fields, never unused bytes of a previous reply.
   subtype Offset is Natural range 0 .. MTU;
   function Match (Pos : Offset; S : String) return Boolean
     with Post => (if Match'Result then S'Length <= Reply.Last - Pos)
   is
   begin
      if S'Length > Reply.Last - Pos then return False; end if;
      for I in 1 .. S'Length loop
         if Reply.Data (Pos + I) /= S (S'First + (I - 1)) then return False; end if;
      end loop;
      return True;
   end Match;
   procedure Expect (Pos : in out Offset; S : String) is
   begin
      if not Match (Pos, S) then Reject (105); end if;
      Pos := Pos + S'Length;
   end Expect;

   procedure Directory is
      Pos : Offset := Tag;
      procedure Entry_Id (Ours : Boolean) is
      begin
         if Ours then Expect (Pos, Child);
         elsif Match (Pos, "-") then Expect (Pos, "-");
         else
            for I in 1 .. 32 loop
               if Pos >= Reply.Last or else Reply.Data (Pos + 1) not in '0' .. '9' | 'a' .. 'f'
               then Reject (106); end if;
               Pos := Pos + 1;
            end loop;
         end if;
      end Entry_Id;
   begin
      Start ("children ");
      Exchange;
      Expect (Pos, "local ");
      Entry_Id (not Peer);
      Expect (Pos, ";peer ");
      Entry_Id (Peer);
      if Pos /= Reply.Last then Reject (107); end if;
   end Directory;

   subtype Count is Natural range 0 .. 240;
   subtype Batch is Positive range 1 .. 32;
   Sealed : Count;
   Batches, Merges, Stored, Duplicates, Fenced : Count := 0;
   Retried : Natural range 0 .. 32 := 0;
   Bases : array (Batch) of Word := (others => 0);

   procedure Receipts (Length : Batch) is
      Pos : Offset := Tag;
      Duplicate : Boolean;
      Rev : Natural;
   begin
      for I in 1 .. Length loop
         if I > 1 then Expect (Pos, ";"); end if;
         if Stored + Duplicates + Fenced >= Sealed then Reject (108); end if;
         if Match (Pos, "closed") or Match (Pos, "stale") then
            Pos := Pos + (if Match (Pos, "closed") then 6 else 5);
            Fenced := Fenced + 1;
         else
            Duplicate := Match (Pos, "duplicate ");
            if Duplicate then Expect (Pos, "duplicate ");
            else Expect (Pos, "stored "); end if;
            Rev := 0;
            while Pos < Reply.Last and then Reply.Data (Pos + 1) in '0' .. '9' loop
               if Rev > 100_000_000 then Reject (109); end if;
               Pos := Pos + 1;
               Rev := 10 * Rev + (Character'Pos (Reply.Data (Pos)) - 48);
            end loop;
            if Word (Rev) <= Bases (I) then Reject (110); end if;
            if Duplicate then Duplicates := Duplicates + 1;
            else Stored := Stored + 1; end if;
         end if;
      end loop;
      if Pos /= Reply.Last then Reject (111); end if;
   end Receipts;

   procedure Fetch (Index : Count; Position : Batch; Row : in out Buffer) is
      Tile, Lane, Base, Size : Word;
   begin
      Put (3, Word (Index));
      Post (12, 4);
      Tile := Get (2);
      Lane := Get (3);
      Base := Get (4);
      Size := Get (5);
      if Tile >= 240 or Lane not in 1 .. (if Peer then 32 else 8)
        or Base not in 1 .. 1000 or Size not in 1 .. 1280 then Reject (112); end if;
      Bases (Position) := Base;
      Row.Last := 0;
      Number (Row, Tile + 1);
      Add (Row, ',');
      Number (Row, Base);
      Add (Row, ',');
      Add (Row, (if Peer then "peer" else "local"));
      Number (Row, Lane);
      Add (Row, ',');
      if Row.Last + Natural (Size) > MTU then Reject (113); end if;
      Read_Bytes (6, Row.Data (Row.Last + 1 .. Row.Last + Natural (Size)));
      for I in Row.Last + 1 .. Row.Last + Natural (Size) loop
         if Row.Data (I) not in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-'
         then Reject (114); end if;
      end loop;
      Row.Last := Row.Last + Natural (Size);
   end Fetch;

   --  Part one replaces the parent's volatile staging area. If the parent
   --  lost it, reread this group from the same sealed rows, once per boot.
   --  Never count a staged fragment as a committed result.
   procedure Replay (First : Count; Length : Batch)
     with Pre => First >= 1 and First + Length - 1 <= 240
   is
      Row : Buffer;
      Part : Batch;
      Flag : Offset;
      procedure Header is
      begin
         Start ("merge ");
         Add (Request, ' ');
         Add (Request, Child);
         Add (Request, (if Peer then " peer " else " local "));
         Number (Request, Word (First));
         Add (Request, ' ');
         Number (Request, Word (Part));
         Flag := Request.Last;
         Add (Request, " more ");
      end Header;
      procedure Send (Final : Boolean; Retry : in out Boolean) is
      begin
         if Final then
            if Flag > MTU - 6 then Reject (115); end if;
            Request.Data (Flag + 2 .. Flag + 5) := "last";
         end if;
         Exchange;
         Retry := Reply.Last = Tag + 5 and then Match (Tag, "retry");
         if Retry then
            if Retried /= 0 then Reject (116); end if;
            Retried := Part;
         elsif Final then
            Receipts (Length);
            if Batches + Part > 240 or Merges = 240 then Reject (117); end if;
            Batches := Batches + Part;
            Merges := Merges + 1;
         elsif Reply.Last /= Tag + 6 or else not Match (Tag, "staged") then
            Reject (118);
         end if;
      end Send;
      Retry : Boolean;
   begin
      loop
         Part := 1;
         Header;
         Retry := False;
         for I in 1 .. Length loop
            Fetch (First + I - 1, I, Row);
            if I > 1 then
               if Request.Last + 1 + Row.Last > MTU then
                  Send (False, Retry);
                  exit when Retry;
                  if Part = 32 then Reject (119); end if;
                  Part := Part + 1;
                  Header;
               else
                  Add (Request, ';');
               end if;
            end if;
            Add (Request, Row.Data (1 .. Row.Last));
         end loop;
         if not Retry then Send (True, Retry); end if;
         exit when not Retry;
      end loop;
   end Replay;

   procedure Finish
     with Pre => Stored + Duplicates + Fenced = Sealed and Merges <= Batches
       and Batches <= Sealed
   is
   begin
      --  Report version 1 includes the durable cut and retried datagrams.
      Put (243, Word (Batches) + Word (Merges) * 2**8 + Word (Stored) * 2**16
           + Word (Duplicates) * 2**24 + Word (Fenced) * 2**32
           + Word (Sealed) * 2**40 + 2**48 + Word (Retried) * 2**56);
      Post (5, 0);
      Reject (120);
   end Finish;

   Mode, Total, N : Word;
   Sent : Count := 0;
   Length : Batch;
begin
   Mode := Get (7);
   Total := Get (12);
   if Mode /= 5 or Total not in 8 | 40 then Reject (121); end if;
   Peer := Total = 40;
   Read_Bytes (3, Parent);
   Read_Bytes (8, Child);
   for I in Child'Range loop
      if Child (I) not in '0' .. '9' | 'a' .. 'f'
        or Parent (I) not in '0' .. '9' | 'a' .. 'f' then Reject (122); end if;
   end loop;
   Put (3, 240);
   Put (4, (if Peer then 32 else 8));
   Put (5, 1);
   for I in Word range 0 .. 3 loop
      N := Get (8 + I);
      Put (6 + I, N);
      N := Get (3 + I);
      Put (10 + I, N);
   end loop;
   Post (12, 1);
   N := Get (2);
   if N > 240 then Reject (123); end if;
   Sealed := Count (N);
   Post (1, 0);
   Directory;
   while Sent < Sealed loop
      Length := Natural'Min (32, Sealed - Sent);
      Replay (Sent + 1, Length);
      Sent := Sent + Length;
   end loop;
   if Stored + Duplicates + Fenced /= Sealed or Merges > Batches or Batches > Sealed
   then Reject (124); end if;
   Finish;
end Reconcile;
