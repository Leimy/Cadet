------------------------------ MODULE Delivery ------------------------------
EXTENDS Naturals
CONSTANTS Replay, LateReply, StaleOffer
VARIABLES phase, work, pool, grant, spent, epoch, offered, compiles, outcomes
vars == <<phase, work, pool, grant, spent, epoch, offered, compiles, outcomes>>

\* Start at the first mux stop. Inner reply consumed, outer ticket live.
Init == /\ phase = "parked" /\ work = 3 /\ pool = 4 /\ grant = 0
        /\ spent = 0 /\ epoch = 1 /\ offered = 0
        /\ compiles = 1 /\ outcomes = 0

Fund == /\ phase = "parked"
        /\ \E n \in 1..pool, seen \in 1..epoch :
             /\ (seen = epoch \/ StaleOffer)
             /\ offered' = seen /\ grant' = n /\ pool' = pool - n
        /\ phase' = "running"
        /\ compiles' = IF Replay THEN compiles + 1 ELSE compiles
        /\ UNCHANGED <<work, spent, epoch, outcomes>>

\* The last instruction submits the reply. Any unused credit goes home.
Run == /\ phase = "running" /\ grant > 0
       /\ spent' = spent + 1 /\ work' = work - 1
       /\ IF work = 1
          THEN /\ phase' = "delivered" /\ outcomes' = outcomes + 1
               /\ pool' = pool + (grant - 1) /\ grant' = 0 /\ epoch' = epoch
          ELSE /\ grant' = grant - 1
               /\ phase' = IF grant = 1 THEN "parked" ELSE "running"
               /\ epoch' = IF grant = 1 THEN epoch + 1 ELSE epoch
               /\ UNCHANGED <<pool, outcomes>>
       /\ UNCHANGED <<offered, compiles>>

\* Model also allows a cancellation to win just after a grant.
Cancel == /\ phase \in {"parked", "running"}
          /\ phase' = "canceled" /\ outcomes' = outcomes + 1
          /\ pool' = pool + grant /\ grant' = 0
          /\ UNCHANGED <<work, spent, epoch, offered, compiles>>

Late == /\ LateReply /\ phase = "canceled"
        /\ phase' = "delivered" /\ outcomes' = outcomes + 1
        /\ UNCHANGED <<work, pool, grant, spent, epoch, offered, compiles>>

Resolve == Fund \/ Cancel
Next == Run \/ Resolve \/ Late
Spec == Init /\ [][Next]_vars /\ WF_vars(Run)
Supervised == Spec /\ WF_vars(Resolve)

NoReplay == compiles = 1
Fresh == phase = "running" => offered = epoch
Once == outcomes = (IF phase \in {"delivered", "canceled"} THEN 1 ELSE 0)
Accounting == /\ pool + grant + spent = 4 /\ work + spent = 3
              /\ (phase = "running") = (grant > 0)
              /\ (phase = "delivered" => work = 0)
Progress == <>(outcomes = 1)
=============================================================================
