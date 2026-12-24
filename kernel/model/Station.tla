--------------------------- MODULE Station ------------------------------
EXTENDS Naturals
\* One local slot in each of two service groups. A request and its reply
\* occupy the shared serial link. The other group's credit can be zero.
CONSTANTS AliasSlot, CrossReply, BorrowCredit, CoupleWait
Groups == {"draw", "udp"}
Other(g) == IF g = "draw" THEN "udp" ELSE "draw"
VARIABLES pending, left, turns, receipts, active, reply
vars == <<pending, left, turns, receipts, active, reply>>

Init ==
    /\ pending = Groups
    /\ left = [g \in Groups |-> 0]
    /\ turns = [g \in Groups |-> 0]
    /\ receipts = turns
    /\ active = "idle" /\ reply = "idle"

Start(g) ==
    /\ active = "idle" /\ g \in pending
    /\ left[g] > 0 \/ (BorrowCredit /\ left[Other(g)] > 0)
    /\ ~CoupleWait \/ left[Other(g)] > 0
    /\ active' = g
    /\ UNCHANGED <<pending, left, turns, receipts, reply>>

Execute ==
    /\ active \in Groups /\ reply = "idle"
    /\ LET target == IF AliasSlot THEN "draw" ELSE active
           payer == IF left[active] = 0 THEN Other(active) ELSE active
       IN /\ left' = [left EXCEPT ![payer] = @ - 1]
          /\ turns' = [turns EXCEPT ![target] = @ + 1]
          /\ reply' = IF CrossReply THEN Other(active) ELSE active
    /\ UNCHANGED <<active, pending, receipts>>

Collect ==
    /\ active \in Groups /\ reply = active
    /\ receipts' = [receipts EXCEPT ![active] = @ + 1]
    /\ pending' = pending \ {active}
    /\ active' = "idle" /\ reply' = "idle"
    /\ UNCHANGED <<left, turns>>

Refuel(g) ==
    /\ g \in pending /\ left[g] = 0 /\ active = "idle"
    /\ left' = [left EXCEPT ![g] = 1]
    /\ UNCHANGED <<pending, turns, receipts, active, reply>>

Next == (\E g \in Groups : Start(g) \/ Refuel(g)) \/ Execute \/ Collect
        \/ (pending = {} /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
OwnCredit == active \in Groups /\ reply = "idle" => left[active] > 0
Separate == \A g \in Groups : turns[g] = receipts[g] + (IF active = g /\ reply # "idle" THEN 1 ELSE 0)
Tagged == reply = "idle" \/ reply = active
Independent == \A g \in pending : active = "idle" /\ left[g] > 0 => ENABLED Start(g)
Complete == <> (pending = {})
=========================================================================
