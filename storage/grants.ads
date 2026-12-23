--  Pure decision procedure for the hosted ledger. SQLite supplies one
--  locked snapshot and persists the indicated transition before dispatch.
package Grants with SPARK_Mode, Pure is
   type Word is mod 2 ** 64 with Convention => C;
   Last_Epoch : constant Word := 2 ** 63 - 1;

   --  Wire operations. Direct is the atomic reserve-and-give shorthand.
   Direct    : constant := 0;
   Reserve   : constant := 1;
   Give      : constant := 2;
   Surrender : constant := 3;
   Compact   : constant := 4;

   --  A missing ticket never denotes an empty slot that Give can fill.
   Vacant    : constant := 0;
   Held      : constant := 1;
   Assigned  : constant := 2;
   Released  : constant := 3;
   Immediate : constant := 4;
   Lost      : constant := 5;

   Funded    : constant := 1;
   Unfunded  : constant := 2;
   Active    : constant := 3;
   Duplicate : constant := 4;
   Conflict  : constant := 5;
   Stale     : constant := 8;
   Busy      : constant := 9;
   Reserved  : constant := 10;
   Returned  : constant := 11;
   Consumed  : constant := 12;
   Compacted : constant := 13;
   Full      : constant := 14;

   --  Decode a row from the storage adapter. An assignment survives the
   --  final receipt. Closing a grant can never make it transferable again.
   function Phase_Of (Ticket, Recipient, Open, Refunded : Word) return Word
     with Export, Convention => C, External_Name => "grant_phase",
       Global => null,
       Post =>
         (Phase_Of'Result = Held) =
           (Ticket = 1 and Recipient = 0 and Open = 1 and Refunded = 0)
         and then (if Recipient = 1 then
                      Phase_Of'Result in Assigned | Immediate)
         and then Phase_Of'Result /= Vacant;

   --  Matches compares immutable request details. Blocked means the
   --  recipient has credit, or the sponsor has open grants for Compact.
   function Decide
     (Op, Epoch, Seen, Phase, Matches, Blocked, Available, Cost : Word)
      return Word
     with Export, Convention => C, External_Name => "grant_decide",
       Global => null,
       Post =>
         (if Seen /= Epoch or Epoch not in 1 .. Last_Epoch then
             Decide'Result = Stale)
         and (if Decide'Result in Funded | Reserved | Returned | Compacted
              then Seen = Epoch and Epoch in 1 .. Last_Epoch)
         and (if Decide'Result = Funded then
                Blocked = 0 and
                ((Op = Give and Phase = Held and Matches = 1)
                 or (Op = Direct and Phase = Vacant and Cost <= Available)))
         and (if Decide'Result = Duplicate then
                Matches = 1 and
                ((Op = Direct and Phase = Immediate)
                 or (Op = Reserve and Phase = Held)
                 or (Op = Give and Phase = Assigned)
                 or (Op = Surrender and Phase = Released)))
         and (if Decide'Result = Reserved then
                Op = Reserve and Phase = Vacant and Cost <= Available)
         and (if Decide'Result = Returned then
                Op = Surrender and Phase = Held and Matches = 1)
         and (if Decide'Result = Compacted then
                Op = Compact and Blocked = 0 and Epoch < Last_Epoch)
         and (if Op in Give | Surrender and Phase /= Held then
                Decide'Result not in Funded | Returned);

   function Advance (Epoch : Word) return Word
     with Export, Convention => C, External_Name => "grant_advance",
       Global => null,
       Post => (if Epoch in 1 .. Last_Epoch - 1 then
                   Advance'Result = Epoch + 1 and Advance'Result > Epoch
                else Advance'Result = Epoch);
end Grants;
