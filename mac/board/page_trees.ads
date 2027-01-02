with Pages; use Pages;
with Page_Spaces; use Page_Spaces;

--  The trusted EL0 issuer alone holds the directory and handles. Clients
--  receive mappings, never authority to present a numeric directory slot.
package Page_Trees with SPARK_Mode is
   type Handle is private;
   Empty : constant Handle;
   function Live (H : Handle) return Boolean;
   function Revision (H : Handle) return Word;
   function Parent (H : Handle) return Word;
   function Second_Parent (H : Handle) return Word;
   function Alternate (H : Handle; K : Key) return Word;
   function Available return Natural;
   function Backing (H : Handle; K : Key) return Word;
   function Readers (Frame : Word) return Natural;

   --  Mount a sealed block once. An empty return means admission failed.
   procedure Open (Version : Word; Root : out Handle);
   procedure Fork (Source : Handle; Actor : Word; K : Key; Draft : out Handle);
   procedure Share (Source : Handle; Actor : Word; Lease : out Handle);
   --  Finish polls collect. Busy keeps every reference. Only a collected
   --  editor returning Commit can convert its lease to a sealed handle.
   Commit : constant Word := 16#5345_414C#;
   procedure Finish (H : Handle; Status : out Word; Published : out Boolean);
   procedure Drop (H : Handle; Released : out Boolean);

   --  A compacted revision retains its identity. Existing reader leases
   --  keep their private manifests. Both prices must use the same unit.
   --  Zero disables automatic copying, including for calibration.
   function Break_Even (Copy_Cost, Extra_Map : Word) return Word
     with Post => ((Break_Even'Result = 0) = (Copy_Cost = 0 or Extra_Map = 0))
       and (if Break_Even'Result > 0 then Break_Even'Result <= Copy_Cost);
   procedure Price (Copy_Cost, Extra_Map : Word);
   procedure Compact (Source : Handle; K : Key; Copied : out Boolean);

   --  Two sealed one-key branches of the same live base. Either branch
   --  may itself be a merge over that key with the same base.
   --  A same-page comparison runs synchronously in a fresh finite actor.
   type Outcome is (Joined, Conflict, Invalid, Full, Unavailable);
   procedure Merge (Source, Left, Right : Handle; Limit : Word;
                    Result : out Handle; Status : out Outcome; At_Word : out Offset);
   Resolver_Role : constant Word := 47;
   procedure Resolve;

   --  Client side. Each editor receives one writable output page.
   function Read (K : Key; J : Offset) return Word with Volatile_Function;
   procedure Edit (K : Key; J : Offset; V : Word);
   Output : constant Word := 16#4018_9000#;
private
   subtype Slot is Positive range 1 .. 8;
   type Handle is record
      Place : Slot;
      Generation : Word;
   end record;
   Empty : constant Handle := (1, 0);
end Page_Trees;
