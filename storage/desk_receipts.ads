with System;
with Grants; use Grants;
with Receipt_Store; use Receipt_Store;
package Desk_Receipts with SPARK_Mode, Preelaborate is
   type Answer is record
      Code, Epoch, Pending, Ms : Word;
      Ref : Name;
   end record with Convention => C;
   procedure Check (DB : System.Address; Op, Seen, Ms, Target : Word;
                    Payer, Actor, Ref : access Name; A : out Answer)
     with Export, Convention => C, External_Name => "desk_receipts";
end Desk_Receipts;
