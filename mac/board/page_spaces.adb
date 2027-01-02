package body Page_Spaces with SPARK_Mode,
  Refined_State => (Local => (Origin, Cursor, Count, Keys, Rows))
is
   subtype Slot is Positive range 1 .. Capacity;
   type Page is array (Offset) of Word;
   Keys : array (Slot) of Key := (others => 0);
   Rows : array (Slot) of Page := (others => (others => 0));
   Origin, Cursor : Word := 0;
   Count : Used := 0;
   function Base return Word is (Origin);
   function Head return Word is (Cursor);
   function Dirty return Used is (Count);

   procedure Fork (Sealed : Word; Accepted : out Boolean) is
   begin
      Accepted := Sealed > 0 and Cursor /= Word'Last and (Origin = 0 or Origin = Sealed);
      if not Accepted then return; end if;
      Origin := Sealed;
      Cursor := Word'Max (Sealed, Cursor + 1);
      Count := 0;
   end Fork;

   function Find (K : Key) return Used with Post => Find'Result <= Count is
   begin
      for I in 1 .. Count loop
         if Keys (I) = K then return I; end if;
      end loop;
      return 0;
   end Find;

   function Get (K : Key; At_Word : Offset) return Word is
      I : constant Used := Find (K);
   begin
      if I /= 0 then return Rows (I) (At_Word); end if;
      return Data (Address (K, At_Word));
   end Get;

   procedure Put (Seen : Word; K : Key; At_Word : Offset; Value : Word; Accepted : out Boolean) is
      I : Used := Find (K);
   begin
      Accepted := False;
      if Origin = 0 or Seen /= Cursor or Cursor = Word'Last then return; end if;
      if I = 0 then
         if Count = Capacity then return; end if;
         I := Count + 1;
         for J in Offset loop
            Rows (I) (J) := Data (Address (K, J));
         end loop;
         Keys (I) := K;
         Count := I;
      end if;
      Rows (I) (At_Word) := Value;
      Cursor := Cursor + 1;
      Accepted := True;
   end Put;
end Page_Spaces;
