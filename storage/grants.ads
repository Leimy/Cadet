--  Pure decision procedure for both Cadet ledgers. SQLite supplies one
--  locked snapshot and persists the indicated transition before dispatch.
package Grants with SPARK_Mode, Pure is
   type Word is mod 2 ** 64 with Convention => C;
   Last_Epoch : constant Word := 2 ** 63 - 1;
   Max_Credit : constant Word := 2 ** 63 - 1;
   Max_Deposit : constant Word := 10 ** 15;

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
   Prepared  : constant := 15;

   --  Previous is zero for a vacant name in the current generation.
   --  Amounts are positive nanoseconds in SQLite's signed integer range.
   function Deposit (Epoch, Seen, Previous, Amount, Total : Word) return Word
     with Export, Convention => C, External_Name => "deposit_decide",
       Global => null,
       Post =>
         (if Seen /= Epoch or Epoch not in 1 .. Last_Epoch then
             Deposit'Result = Stale)
         and (if Deposit'Result = Funded then
                 Seen = Epoch and Epoch in 1 .. Last_Epoch and Previous = 0
                 and Amount in 1 .. Max_Deposit and Total <= Max_Credit - Amount
                 and Total + Amount > Total and Total + Amount <= Max_Credit)
         and (if Deposit'Result = Duplicate then
                 Seen = Epoch and Previous = Amount and Amount > 0)
         and (if Previous /= 0 then Deposit'Result /= Funded)
         and (if Seen = Epoch and Epoch in 1 .. Last_Epoch
                 and Amount in 1 .. Max_Deposit then
                (if Previous = Amount then Deposit'Result = Duplicate
                 elsif Previous /= 0 then Deposit'Result = Conflict
                 elsif Total > Max_Credit - Amount then Deposit'Result = Full
                 else Deposit'Result = Funded))
         and (Deposit'Result in Stale | Conflict | Duplicate | Full | Funded);

   --  A receipt answers a different question from admission. Closed names
   --  are conclusive only when we have a complete record of that cut.
   Unknown       : constant := 1;
   Committed     : constant := 2;
   Not_Committed : constant := 3;
   Mismatch      : constant := 4;
   Still_Open    : constant := 5;
   Future        : constant := 6;

   function Outcome (Epoch, Seen, Sealed, Previous, Amount : Word) return Word
     with Export, Convention => C, External_Name => "deposit_outcome",
       Global => null,
       Post =>
         (Outcome'Result in Unknown .. Future)
         and (if Seen < Epoch and Sealed /= 1 then Outcome'Result = Unknown)
         and (if Outcome'Result = Committed then
                 Previous = Amount and Amount > 0 and Seen <= Epoch
                 and (Seen = Epoch or Sealed = 1))
         and (if Outcome'Result = Not_Committed then
                 Seen < Epoch and Sealed = 1 and Previous = 0)
         and (if Epoch in 1 .. Last_Epoch and Seen in 1 .. Epoch
                 and (Seen = Epoch or Sealed = 1) and Amount in 1 .. Max_Deposit
              then (if Previous = Amount then Outcome'Result = Committed
                    elsif Previous /= 0 then Outcome'Result = Mismatch
                    elsif Seen < Epoch then Outcome'Result = Not_Committed
                    else Outcome'Result = Still_Open));

   function May_Forget (Epoch, Seen : Word) return Word
     with Export, Convention => C, External_Name => "deposit_may_forget",
       Global => null,
       Post => May_Forget'Result =
         (if Seen > 0 and Seen < Epoch and Epoch <= Last_Epoch then 1 else 0);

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

   --  Guest handoff. The first commit pins the recipient and the debit.
   --  Only the issuer may claim that exact pending row in a second
   --  transaction. The ordinary duplicate check must agree before reuse.
   function Handoff
     (Op, Decision, Pending, Matches, Blocked, Claim, Id : Word) return Word
     with Export, Convention => C, External_Name => "grant_handoff",
       Global => null,
       Post =>
         (if Decision = Stale then Handoff'Result = Stale)
         and (if Handoff'Result = Funded then
                Op in Direct | Give and Decision = Duplicate
                and Pending = 1 and Matches = 1 and Blocked = 0
                and Claim /= 0 and Claim = Id)
         and (if Handoff'Result = Prepared then
                Op in Direct | Give and Claim = 0 and Blocked = 0
                and ((Decision = Funded and Pending = 0)
                     or (Decision = Duplicate and Matches = 1 and Pending = 1)))
         and (if Claim /= 0 then Handoff'Result in Stale | Funded)
         and (if Decision = Duplicate and Pending = 0 and Claim = 0 then
                Handoff'Result = Duplicate);

   function Advance (Epoch : Word) return Word
     with Export, Convention => C, External_Name => "grant_advance",
       Global => null,
       Post => (if Epoch in 1 .. Last_Epoch - 1 then
                   Advance'Result = Epoch + 1 and Advance'Result > Epoch
                else Advance'Result = Epoch);
end Grants;
