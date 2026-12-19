---------------------------- MODULE Settlement -----------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS EarlyRefund, StaleAck, DoubleAck, LateReturn
\* Three local one-tick leases and a remote two-tick lease. No join policy.
Local == 1..3
Share == 2
Total == Cardinality(Local) + Share
VARIABLES epoch, live, replied, phase, cost, held, root, billed, accepted
vars == <<epoch, live, replied, phase, cost, held, root, billed, accepted>>

Init == /\ epoch = 1 /\ live = Local /\ replied = {}
        /\ phase = "running" /\ cost = 0 /\ held = Share
        /\ root = 0 /\ billed = 0 /\ accepted = 0

\* Each local completion consumes a unique source and returns a tick.
Return(i) == /\ epoch = 1 /\ i \in live
             /\ live' = live \ {i} /\ replied' = replied \cup {i}
             /\ root' = root + 1
             /\ UNCHANGED <<epoch, phase, cost, held, billed, accepted>>

\* This decision may come at any time, irrespective of the replies.
Revoke == /\ epoch = 1 /\ epoch' = 2 /\ live' = {}
          /\ root' = root + Cardinality(live) + (IF EarlyRefund THEN held ELSE 0)
          /\ held' = IF EarlyRefund THEN 0 ELSE held
          /\ UNCHANGED <<replied, phase, cost, billed, accepted>>

\* CPU 1 can continue to run after revoke until the interrupt is taken.
Run == /\ phase = "running" /\ cost < Share /\ cost' = cost + 1
       /\ UNCHANGED <<epoch, live, replied, phase, held, root, billed, accepted>>
Stop == /\ epoch = 2 /\ phase = "running" /\ phase' = "stopped"
        /\ UNCHANGED <<epoch, live, replied, cost, held, root, billed, accepted>>

Collect(k) ==
    /\ epoch = 2 /\ (k + 1 = epoch \/ StaleAck)
    /\ (phase = "stopped" \/ (DoubleAck /\ phase = "settled" /\ accepted = 1))
    /\ accepted' = k /\ phase' = "settled" /\ held' = 0
    /\ billed' = billed + cost /\ root' = root + (Share - cost)
    /\ UNCHANGED <<epoch, live, replied, cost>>

Replay == /\ LateReturn /\ epoch = 2 /\ 4 \notin replied
          /\ replied' = replied \cup {4}
          /\ UNCHANGED <<epoch, live, phase, cost, held, root, billed, accepted>>

Next == Revoke \/ Run \/ Stop \/ Replay \/ (\E i \in Local : Return(i))
        \/ (\E k \in 1..2 : Collect(k))
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)

Reserved == phase # "settled" => held = Share
Conserved == root + Cardinality(live) + held + billed = Total
Fresh == phase = "settled" => accepted + 1 = epoch
NoLateReturn == replied \subseteq Local
Charged == phase = "settled" => billed = cost
Progress == <>(phase = "settled")
============================================================================
