with Keel;
-- Pure proposals. The port installs an entire proposal with one CAS, or
-- recomputes it from the winning state. Zero is never a successful update.
package Domain with SPARK_Mode, Pure is
   subtype Word is Keel.Word;
   use type Keel.Word;
   Post_Call : constant := 1;
   Cancel    : constant := 2;
   Commit    : constant := 3;
   Pause     : constant := 4;
   Reply     : constant := 5;
   Drain     : constant := 6;

   Running   : constant Word := 32;
   Slice     : constant Word := 2 ** 8;
   Bell      : constant Word := 2 ** 24;
   Revision  : constant Word := 2 ** 40;
   function Version (S : Word) return Word is (S / Revision);
   function Epoch (S : Word) return Word is (S / Slice mod 65536);
   function Notice (S : Word) return Word is (S / Bell mod 65536);
   function Owner (S : Word) return Word is (S / 8 mod 4);
   function Active (S : Word) return Boolean is ((S and Running) /= 0);
   function Bit (Id : Word) return Word is
     (case Id is when 1 => 1, when 2 => 2, when 3 => 4, when others => 0);

   function Pending (S, Target : Word) return Word
     with Global => null, Export, Convention => C, External_Name => "pending_notice",
          Post => Pending'Result =
            (if Target /= 0 and Notice (S) = Target then 1 else 0);

   function Change (S, Op, Id, Seen : Word) return Word
     with Global => null, Export, Convention => C, External_Name => "change_view",
     Post => (if Change'Result /= 0 then
                Version (Change'Result) = Version (S) + 1
                and (if Op = Commit then Seen = Version (S)
                       and Epoch (Change'Result) = Epoch (S) + 1
                       and Active (Change'Result)
                     else Epoch (Change'Result) = Epoch (S))
                and (if Op = Cancel then
                       Owner (S) /= Id and Owner (Change'Result) = Owner (S)
                       and (S and Bit (Id)) /= 0
                       and (Change'Result and 7) = (S and 7 and not Bit (Id))
                       and Notice (Change'Result) =
                         (if Active (S) then Epoch (S) else Notice (S)))
                and (if Op = Drain then Notice (Change'Result) = 0
                       and (Change'Result and 31) = (S and 31)
                       and Active (Change'Result) =
                         (Active (S) and Notice (S) /= Epoch (S))));
end Domain;
