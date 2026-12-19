--------------------------- MODULE Inversion ---------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS NoBoost, Steal, Sticky, Rebind
Clients == {1,2,3}
Other == 4
VARIABLES editor, incoming, ready, owner, charged, work, violation
vars == <<editor, incoming, ready, owner, charged, work, violation>>

\* The build owns the continuation and already spent one unit.
Init == /\ editor \in {0,2,3}
        /\ incoming = {2,3} /\ ready = {1,Other} /\ owner = 1
        /\ work = [i \in Clients |-> IF i = 1 THEN 1 ELSE 0]
        /\ charged = work /\ violation = "none"

Post(i) == /\ i \in incoming
           /\ incoming' = incoming \ {i} /\ ready' = ready \cup {i}
           /\ UNCHANGED <<editor, owner, charged, work, violation>>

\* Extra model case. A queued request can disappear before a decision.
Cancel(i) == /\ i \in ready /\ i \in {2,3}
             /\ ready' = ready \ {i}
             /\ UNCHANGED <<editor, incoming, owner, charged, work, violation>>

Urgent == editor \in ready
Boost == (Urgent \/ (Sticky /\ editor # 0)) /\ ~NoBoost
NextJob == IF owner # 0
           THEN IF Rebind /\ Urgent THEN editor
                ELSE IF Boost \/ Other \notin ready THEN owner ELSE Other
           ELSE IF Urgent THEN editor
                ELSE IF Other \in ready THEN Other
                     ELSE CHOOSE i \in ready : TRUE

\* The guest waits for both arrivals. Collapse a dispatch to one service unit
\* ending in reply. Other runs under its own independent reservation.
Run == /\ incoming = {} /\ ready # {}
       /\ LET j == NextJob
              payer == IF Steal /\ Urgent /\ j = owner THEN editor ELSE j
          IN /\ ready' = ready \ {j}
             /\ owner' = IF j = owner THEN 0 ELSE owner
             /\ violation' = IF owner # 0 /\ j \notin {owner,Other} THEN "rebound"
                              ELSE IF Urgent /\ j = Other THEN "inversion"
                              ELSE IF ~Urgent /\ Other \in ready /\ j # Other THEN "stale"
                              ELSE violation
             /\ work' = IF j = Other THEN work ELSE [work EXCEPT ![j] = @+1]
             /\ charged' = IF j = Other THEN charged
                            ELSE [charged EXCEPT ![payer] = @+1]
       /\ UNCHANGED <<incoming,editor>>

Next == Run \/ (\E i \in {2,3} : Post(i) \/ Cancel(i))
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Binding == violation # "rebound"
Attribution == charged = work
Inheritance == violation # "inversion"
DropBoost == violation # "stale"
Progress == <>(ready = {} /\ incoming = {} /\ owner = 0)
=========================================================================
