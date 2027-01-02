with Pages; use Pages;
with Buffer_Window; use Buffer_Window;

--  One boot-local immutable Space bound at ipc_data. Each EL0 actor can
--  keep one private branch. Keys are page numbers, values are 4 KiB.
package Page_Spaces with SPARK_Mode, Abstract_State => Local, Initializes => Local is
   pragma Unevaluated_Use_Of_Old (Allow);
   Words : constant := 512;
   Capacity : constant := 4;
   subtype Key is Word range 0 .. 511;
   subtype Offset is Word range 0 .. Words - 1;
   subtype Used is Natural range 0 .. Capacity;
   function Address (K : Key; At_Word : Offset) return Index is (K * Words + At_Word);
   function Base return Word with Global => Local;
   function Head return Word with Global => Local;
   function Dirty return Used with Global => Local;

   --  Replaces a discarded draft. The identity is local to the execution.
   procedure Fork (Sealed : Word; Accepted : out Boolean)
     with Global => (In_Out => Local), Post =>
       (if Accepted then Base = Sealed and Head > Head'Old and Dirty = 0
        else Base = Base'Old and Head = Head'Old and Dirty = Dirty'Old);

   function Get (K : Key; At_Word : Offset) return Word
     with Volatile_Function, Global => (Input => (Local, Data));

   --  Explicit copy on first edit. The shared mapping is input only.
   procedure Put (Seen : Word; K : Key; At_Word : Offset; Value : Word; Accepted : out Boolean)
     with Global => (Input => Data, In_Out => Local),
       Post => Base = Base'Old and then
         (if Accepted then Seen = Head'Old and Head = Seen + 1
             and Dirty in Dirty'Old .. Dirty'Old + 1
          else Head = Head'Old and Dirty = Dirty'Old);
end Page_Spaces;
