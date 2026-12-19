----------------------------- MODULE Sponsor -----------------------------
EXTENDS Naturals
CONSTANTS CheckOwner, CheckTicket, PreservePC
VARIABLES mode, owner, ticket, free, held, spent, pc, revokedByOther

vars == <<mode, owner, ticket, free, held, spent, pc, revokedByOther>>
Sponsors == {"A", "B", "C"}

\* One actor, one instruction per tick. A has already supplied two ticks.
\* A, B and C each have a first grant with numeric epoch 1.
Init == /\ mode = "running" /\ owner = "A" /\ ticket = 1
        /\ free = [i \in Sponsors |-> IF i = "A" THEN 0 ELSE 2]
        /\ held = 2 /\ spent = [i \in Sponsors |-> 0]
        /\ pc = 0 /\ revokedByOther = FALSE

Tick == /\ mode = "running" /\ held > 0
        /\ held' = held - 1 /\ pc' = pc + 1
        /\ spent' = [spent EXCEPT ![owner] = @ + 1]
        /\ UNCHANGED <<mode, owner, ticket, free, revokedByOther>>

Stop == /\ mode = "running" /\ spent[owner] > 0
        /\ mode' = "paused"
        /\ UNCHANGED <<owner, ticket, free, held, spent, pc, revokedByOther>>

Recall(i) ==
    /\ mode \in {"paused", "ready"}
    /\ i = owner \/ (~CheckOwner /\ i = "A")
    /\ revokedByOther' = (i # owner)
    /\ free' = [free EXCEPT ![owner] = @ + held]
    /\ mode' = "parked" /\ ticket' = ticket + 1
    /\ owner' = "none" /\ held' = 0
    /\ UNCHANGED <<pc, spent>>

\* B and C race with authorizations for the SAME second parking event.
Attach(i) ==
    /\ mode = "parked" /\ i \in {"B", "C"} /\ free[i] = 2
    /\ ticket = 2 \/ ~CheckTicket
    /\ mode' = "ready" /\ owner' = i
    /\ free' = [free EXCEPT ![i] = 0] /\ held' = 2
    /\ pc' = IF PreservePC THEN pc ELSE 0
    /\ UNCHANGED <<ticket, spent, revokedByOther>>

Run == /\ mode = "ready" /\ mode' = "running"
       /\ UNCHANGED <<owner, ticket, free, held, spent, pc, revokedByOther>>

Next == Tick \/ Stop \/ Run \/ (\E i \in Sponsors: Recall(i) \/ Attach(i))
Spec == Init /\ [][Next]_vars
Exclusive == ~revokedByOther
Current == mode = "parked" \/ ticket \in {1, 2}
Continuous == pc = spent["A"] + spent["B"] + spent["C"]
Conserved == \A i \in Sponsors: free[i] + spent[i] + (IF i = owner THEN held ELSE 0) = 2
=============================================================================
