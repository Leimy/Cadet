-- A bounded, single-writer-per-key Space. The receiver supplies the key
-- from a capability and the lifecycle from its trusted issuer. Only the
-- serial and payload arrive from a publisher. All state belongs to EL0.
generic
   type Key is (<>);
   type Value is private;
   Blank : Value;
package Guest_Spaces with SPARK_Mode is
   type Number is mod 2 ** 64;
   Span : constant Number := 2 ** 32;
   type Action is (Vacant, Create, Change, Delete);
   type Event is record
      Owner : Key := Key'First;
      Kind : Action := Vacant;
      Version, Stamp : Number := 0;
      Data : Value := Blank;
   end record;
   function Present (E : Event) return Boolean is (E.Kind in Create | Change);

   -- Keep the state at Cut and every event since. A lagging reader
   -- can reconstruct a consistent snapshot even after the ring wraps.
   Capacity : constant := 10;
   subtype Position is Integer range 0 .. Capacity - 1;
   type Rows is array (Key) of Event;
   type Journal is array (Position) of Event;
   type Lifetimes is array (Key) of Number;
   type Space is record
      Cursor, Cut : Number := 0;
      Base, Current : Rows;
      Log : Journal;
      Life : Lifetimes := (others => 0);
   end record;

   -- Even = running or suspended, odd = irrevocably retired.
   function Accepts (S : Space; K : Key; Stamp : Number) return Boolean is
     (S.Life (K) = 2 * (Stamp / Span)
      and then Stamp mod Span /= 0 and then Stamp > S.Current (K).Stamp
      and then S.Cursor < 2**63 - 1);

   procedure Publish (S : in out Space; K : Key; Stamp : Number; Data : Value)
     with Post =>
       (if Accepts (S'Old, K, Stamp) then
           S.Cursor = S.Cursor'Old + 1 and then Present (S.Current (K))
           and then S.Current (K).Stamp = Stamp and then S.Current (K).Data = Data
        else S = S'Old)
       and then (for all J in Key => (if J /= K then S.Current (J) = S'Old.Current (J)));

   procedure Advance (S : in out Space; K : Key; Life : Number)
     with Post =>
       (if Life > S'Old.Life (K) then
           S.Life (K) = Life and then not Present (S.Current (K))
        else S = S'Old)
       and then (for all J in Key => (if J /= K then S.Current (J) = S'Old.Current (J)));
end Guest_Spaces;
