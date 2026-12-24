with System;
with Grants; use Grants;
with Reconciliation; use Reconciliation;
package Receipt_Store with SPARK_Mode, Preelaborate is
   subtype Name is String (1 .. 41);
   Empty : constant Name := (others => Character'Val (0));
   Owner : constant Name := (1 => 'u', 2 => 's', 3 => 'e', 4 => 'r', others => Character'Val (0));
   type Request is record
      Op : Action;
      Payer, Actor, Ref : Name;
      Epoch, Ms, Expected : Word;
   end record;
   type Reply is record
      Status : Result := Failed;
      Epoch, Ms, Pending : Word := 0;
      Ref : Name := Empty;
   end record;

   --  Same private SQLite connection as the ledger in the guest.
   --  The hosted command uses a separate short transaction before submit.
   function Install (DB : System.Address; Guest : Boolean) return Boolean;
   procedure Run (DB : System.Address; Q : Request; R : out Reply);
end Receipt_Store;
