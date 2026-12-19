------------------------------ MODULE Passive ------------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS DoubleBind, CrossCharge, Leak, Rescue
Clients == {1, 2}
Grant == [i \in Clients |-> i + 1]
Zero == [i \in Clients |-> 0]
VARIABLES phase, active, pending, held, spent, work, returned, wakes
vars == <<phase, active, pending, held, spent, work, returned, wakes>>

\* Both synchronous calls have reserved their grants at the start gate.
Init == /\ phase = "dormant" /\ active = {} /\ pending = Clients
        /\ held = Grant /\ spent = Zero /\ returned = Zero
        /\ work = Zero /\ wakes = Zero

Claim(i) ==
    /\ i \in pending
    /\ phase = "dormant" \/ (DoubleBind /\ phase = "running")
    /\ active' = active \cup {i} /\ phase' = "running"
    /\ pending' = pending \ {i}
    /\ UNCHANGED <<held, spent, work, returned, wakes>>

Tick(i, payer) ==
    /\ phase = "running" /\ i \in active
    /\ payer = i \/ CrossCharge
    /\ held[payer] > 0
    /\ held' = [held EXCEPT ![payer] = @ - 1]
    /\ spent' = [spent EXCEPT ![payer] = @ + 1]
    /\ work' = [work EXCEPT ![i] = @ + 1]
    /\ UNCHANGED <<phase, active, pending, returned, wakes>>

\* A clean reply publishes the saved continuation to the sole waiter.
Reply(i) ==
    /\ phase = "running" /\ i \in active /\ held[i] > 0
    /\ phase' = IF pending = {} THEN "done" ELSE "running"
    /\ active' = pending /\ pending' = {}
    /\ returned' = [returned EXCEPT ![i] = held[i]]
    /\ held' = [held EXCEPT ![i] = 0]
    /\ wakes' = [wakes EXCEPT ![i] = @ + 1]
    /\ UNCHANGED <<spent, work>>

\* Collapse the timer stop and the waiter's subsequent Busy settlement.
Expire(i) ==
    /\ phase = "running" /\ i \in active /\ held[i] = 0
    /\ phase' = "parked" /\ pending' = {}
    /\ active' = IF Rescue THEN pending ELSE {}
    /\ returned' = IF Leak THEN returned
                   ELSE [j \in Clients |-> returned[j] + held[j]]
    /\ held' = Zero
    /\ wakes' = [j \in Clients |-> IF j \in pending \cup {i}
                                   THEN wakes[j] + 1 ELSE wakes[j]]
    /\ UNCHANGED <<spent, work>>

Next == \E i \in Clients :
           Claim(i) \/ Reply(i) \/ Expire(i) \/ (\E j \in Clients : Tick(i,j))
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Exclusive == Cardinality(active) <= 1
Attribution == spent = work
Conserved == \A i \in Clients : held[i] + spent[i] + returned[i] = Grant[i]
Waiting == \A i \in pending : held[i] = Grant[i] /\ spent[i] = 0
Quarantined == phase = "parked" => active = {}
Terminal == phase \in {"done", "parked"}
Once == \A i \in Clients :
           /\ wakes[i] <= 1
           /\ (Terminal => (wakes[i] = 1 /\ held[i] = 0))
Progress == <>Terminal
=============================================================================
