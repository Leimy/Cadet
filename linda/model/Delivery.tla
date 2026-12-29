---------------------------- MODULE Delivery ----------------------------
EXTENDS Naturals, FiniteSets
\* Start at GO with a single registered child. Two saved tiles can be
\* replayed in full. A ticket may have changed hands before the merge.
CONSTANTS EarlyClose, ForgetPending, OldOwner, ChargeRetry
Keys == {1, 2}
VARIABLES winners, moved, writes, reply, receipt, settled, pending
Init == /\ winners = {} /\ moved = {} /\ writes = 0
        /\ reply = FALSE /\ receipt = FALSE /\ settled = FALSE /\ pending = TRUE
Move == /\ moved = {} /\ 2 \notin winners /\ moved' = {2}
        /\ UNCHANGED <<winners, writes, reply, receipt, settled, pending>>
\* Losing the last confirmation can replay even a settled delivery.
Merge == /\ pending
         /\ LET allowed == IF OldOwner THEN Keys ELSE Keys \ moved
            IN /\ winners' = winners \cup allowed
               /\ writes' = writes + Cardinality(IF ChargeRetry THEN allowed ELSE allowed \ winners)
         /\ reply' = TRUE
         /\ UNCHANGED <<moved, receipt, settled, pending>>
Record == /\ reply /\ receipt' = TRUE
          /\ UNCHANGED <<winners, moved, writes, reply, settled, pending>>
Close == /\ pending /\ (receipt \/ EarlyClose) /\ settled' = TRUE
         /\ UNCHANGED <<winners, moved, writes, reply, receipt, pending>>
Retire == /\ settled /\ receipt /\ pending' = FALSE
          /\ UNCHANGED <<winners, moved, writes, reply, receipt, settled>>
Disconnect == /\ reply' = FALSE
              /\ pending' = IF ForgetPending THEN FALSE ELSE pending
              /\ UNCHANGED <<winners, moved, writes, receipt, settled>>
Next == Move \/ Merge \/ Record \/ Close \/ Retire \/ Disconnect
Outstanding == ~settled => pending
Confirmed == settled => receipt /\ winners \cup moved = Keys
Owner == winners \cap moved = {}
Once == writes = Cardinality(winners)
=========================================================================
