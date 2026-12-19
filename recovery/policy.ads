with Keel; use Keel;

--  EL0 only. One recovery allowance per funding period, two principals.
package Policy with Pure, SPARK_Mode is
   subtype Principal is Word range 1 .. 2;
   subtype Credits is Word range 0 .. 4;
   type Phase is (Free, Held, Repairing, Quarantined);
   for Phase'Size use 64;
   type Record_State is record
      Last : Word;
      Status : Phase;
   end record;
   type Records is array (Principal) of Record_State;
   type Balances is array (Principal) of Credits;
   type Book is record
      Jobs : Records;
      Left : Balances;
      Shared : Word;
   end record with Convention => C;
   for Book'Size use 448;

   Admit : constant Word := 1;
   Complete : constant Word := 2;
   Abandon : constant Word := 3;
   Repaired : constant Word := 4;
   Timeout : constant Word := 5;

   function Account (B : Book; Id : Principal) return Principal is
     (if B.Shared = 0 then Id else 1);

   procedure Init (B : out Book; Shared : Word)
     with Export, Convention => C, External_Name => "policy_init", Global => null,
       Post => B.Shared = Shared and B.Jobs = Records'(others => (0, Free))
         and B.Left = (if Shared = 0 then (2, 2) else (4, 0));

   --  Returns 1 for an accepted transition. Only a successful Abandon
   --  authorizes a single invocation of the supervisor's timed job.
   procedure Step (B : in out Book; Id, Op, Ticket : Word; Reply : out Word)
     with Export, Convention => C, External_Name => "policy_step", Global => null,
       Post => Reply <= 1 and B.Shared = B'Old.Shared
         and (if Reply = 0 then B = B'Old)
         and (if Id not in Principal then Reply = 0
              else B.Jobs (3 - Id) = B'Old.Jobs (3 - Id)
                and (if B.Shared = 0 then B.Left (3 - Id) = B'Old.Left (3 - Id))
                and (if B'Old.Jobs (Id).Status = Quarantined then Reply = 0)
                and (if Reply = 1 then
                     (case Op is
                        when Admit =>
                           B'Old.Jobs (Id).Status = Free
                           and Ticket > B'Old.Jobs (Id).Last
                           and B.Jobs (Id) = (Ticket, Held)
                           and B'Old.Left (Account (B, Id)) > 0
                           and B.Left (Account (B, Id)) = B'Old.Left (Account (B, Id)) - 1,
                        when Complete =>
                           B'Old.Jobs (Id) = (Ticket, Held)
                           and B.Jobs (Id) = (Ticket, Free)
                           and B.Left (Account (B, Id)) = B'Old.Left (Account (B, Id)) + 1,
                        when Abandon =>
                           B'Old.Jobs (Id) = (Ticket, Held)
                           and B.Jobs (Id) = (Ticket, Repairing) and B.Left = B'Old.Left,
                        when Repaired | Timeout =>
                           B'Old.Jobs (Id) = (Ticket, Repairing)
                           and B.Jobs (Id) = (Ticket, (if Op = Repaired then Free else Quarantined))
                           and B.Left = B'Old.Left,
                        when others => False)));
end Policy;
