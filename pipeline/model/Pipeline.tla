---------------------------- MODULE Pipeline ----------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS Depth, Grant, CopyOnMove, Refill, LateSpend, LateReply
VARIABLES current, rights, left, spent, refund, result, frozen, wakes
vars == <<current, rights, left, spent, refund, result, frozen, wakes>>

Init == /\ current = 1 /\ rights = {1} /\ left = Grant
        /\ spent = 0 /\ refund = 0 /\ frozen = 0
        /\ result = "open" /\ wakes = 0

Spend == /\ result = "open" /\ left > 0 /\ current \in rights
         /\ spent' = spent + 1 /\ left' = left - 1
         /\ UNCHANGED <<current, rights, refund, result, frozen, wakes>>

Forward == /\ result = "open" /\ current < Depth /\ left > 0
           /\ current' = current + 1
           /\ rights' = IF CopyOnMove THEN rights \cup {current'} ELSE {current'}
           /\ left' = IF Refill THEN Grant ELSE left
           /\ UNCHANGED <<spent, refund, result, frozen, wakes>>

Close(op) == /\ result = "open"
             /\ (op = "cancel" \/ (current = Depth /\ current \in rights))
             /\ result' = op /\ rights' = {} /\ wakes' = wakes + 1
             /\ left' = 0 /\ refund' = left /\ frozen' = spent
             /\ UNCHANGED <<spent, current>>

\* Deliberate faults for the checker. An old holder can steal refunded
\* time without changing the sum, or complete the canceled call twice.
Steal == /\ LateSpend /\ result = "cancel" /\ refund > 0
         /\ spent' = spent + 1 /\ refund' = refund - 1
         /\ UNCHANGED <<current, rights, left, result, frozen, wakes>>
Replay == /\ LateReply /\ result = "cancel" /\ current = Depth
          /\ result' = "reply" /\ wakes' = wakes + 1
          /\ UNCHANGED <<current, rights, left, spent, refund, frozen>>

Next == Spend \/ Forward \/ Close("cancel") \/ Close("reply") \/ Steal \/ Replay
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Affine == rights = (IF result = "open" THEN {current} ELSE {})
Conserved == left + spent + refund = Grant
Stopped == result # "open" => spent = frozen
Once == wakes = (IF result = "open" THEN 0 ELSE 1)
Progress == <>(wakes = 1)
==========================================================================
