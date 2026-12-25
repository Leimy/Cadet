------------------------------ MODULE Book ------------------------------
EXTENDS Naturals
\* Project the four-row transaction onto one actor. Each grant has two
\* units. A crash loses the execution and preserves the committed row.
CONSTANTS RunEarly, RecycleHold, BillBook, Redirect
VARIABLES recipient, phase, count, held, left, spent, lost, returned, reserve, work
vars == <<recipient,phase,count,held,left,spent,lost,returned,reserve,work>>
Init ==
    /\ recipient = 0
    /\ phase = "boot" /\ count = 0 /\ held = 0 /\ left = 0
    /\ spent = 0 /\ lost = 0 /\ returned = 0 /\ reserve = 6 /\ work = 0
Commit ==
    /\ phase \in {"boot","empty"} /\ count < 3
    /\ recipient' = 0
    /\ phase' = "reserved" /\ count' = count + 1 /\ held' = 2
    /\ lost' = lost + IF phase = "boot" /\ ~RecycleHold THEN held ELSE 0
    /\ spent' = spent + IF phase = "empty" THEN held ELSE 0
    /\ reserve' = reserve - 1 /\ work' = work + 1
    /\ UNCHANGED <<left,returned>>
Issue ==
    /\ phase = "reserved" \/ (RunEarly /\ phase = "boot")
    /\ recipient' = IF Redirect THEN 2 ELSE 1
    /\ phase' = "active" /\ left' = 2
    /\ UNCHANGED <<count,held,spent,lost,returned,reserve,work>>
Run ==
    /\ UNCHANGED recipient
    /\ phase = "active" /\ left' = left - 1
    /\ phase' = IF left' = 0 THEN "empty" ELSE "active"
    /\ reserve' = IF BillBook THEN reserve - 1 ELSE reserve
    /\ UNCHANGED <<count,held,spent,lost,returned,work>>
Close ==
    /\ phase \in {"active","empty"} /\ phase' = "boot"
    /\ recipient' = 0
    /\ spent' = spent + held - left /\ returned' = returned + left
    /\ left' = 0 /\ held' = 0 /\ work' = work + 1 /\ reserve' = reserve - 1
    /\ UNCHANGED <<count,lost>>
Crash ==
    /\ recipient' = 0
    /\ phase' = "boot" /\ left' = 0
    /\ UNCHANGED <<count,held,spent,lost,returned,reserve,work>>
Next == Commit \/ Issue \/ Run \/ Close \/ Crash
\* The one modeled grant is always approved for slot 1.
Matched == left = 0 \/ recipient = 1
Backed == left <= held
Conserved == 2*count = spent + lost + returned + held
Independent == reserve + work = 6
=========================================================================
