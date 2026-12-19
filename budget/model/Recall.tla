------------------------------ MODULE Recall ------------------------------
EXTENDS Naturals
CONSTANTS WaitForStop, CheckEpoch, AllowReplay
VARIABLES phase, cpu, wallet, root, direct, leaf, spent, refund, sibling
vars == <<phase, cpu, wallet, root, direct, leaf, spent, refund, sibling>>

\* A remote CPU can hold either portion of grant 1. The sibling starts
\* with its own two ticks. A fresh grant will reuse the branch at epoch 2.
Init == /\ phase = "live" /\ cpu = "idle" /\ wallet = 0
        /\ root = 2 /\ direct = 2 /\ leaf = 2 /\ spent = 0
        /\ refund = 0 /\ sibling = 2

Dispatch == /\ cpu = "idle"
            /\ (phase = "live" \/ (phase = "new" /\ ~CheckEpoch))
            /\ \E who \in {"child", "descendant"}:
                /\ cpu' = who
                /\ wallet' = IF who = "child" THEN direct ELSE leaf
                /\ wallet' > 0
                /\ direct' = IF who = "child" THEN 0 ELSE direct
                /\ leaf' = IF who = "descendant" THEN 0 ELSE leaf
            /\ UNCHANGED <<phase, root, spent, refund, sibling>>

\* The target can spend time after the request, until the stop arrives.
Tick == /\ cpu # "idle" /\ wallet > 0
        /\ wallet' = wallet - 1 /\ spent' = spent + 1
        /\ UNCHANGED <<phase, cpu, root, direct, leaf, refund, sibling>>

Request == /\ phase = "live" /\ phase' = "closing"
           /\ UNCHANGED <<cpu, wallet, root, direct, leaf, spent, refund, sibling>>

\* A yield just before the request and a stop just after it both settle once.
Stop == /\ cpu # "idle" /\ cpu' = "idle" /\ wallet' = 0
        /\ direct' = IF cpu = "child" THEN direct + wallet ELSE direct
        /\ leaf' = IF cpu = "descendant" THEN leaf + wallet ELSE leaf
        /\ UNCHANGED <<phase, root, spent, refund, sibling>>

Commit == /\ phase = "closing" /\ (cpu = "idle" \/ ~WaitForStop)
          /\ phase' = "closed" /\ refund' = direct + leaf + wallet
          /\ root' = root + refund' /\ direct' = 0 /\ leaf' = 0
          /\ UNCHANGED <<cpu, wallet, spent, sibling>>

Reissue == /\ phase = "closed" /\ phase' = "new"
           /\ root' = root - 1 /\ direct' = 1
           /\ UNCHANGED <<cpu, wallet, leaf, spent, refund, sibling>>

Replay == /\ AllowReplay /\ phase \in {"closed", "new"} /\ refund > 0
          /\ root' = root + refund
          /\ UNCHANGED <<phase, cpu, wallet, direct, leaf, spent, refund, sibling>>

Next == Dispatch \/ Tick \/ Request \/ Stop \/ Commit \/ Reissue \/ Replay
Spec == Init /\ [][Next]_vars /\ WF_vars(Stop) /\ WF_vars(Commit)
Stopped == phase \in {"closed", "new"} => cpu = "idle"
Conserved == root + direct + leaf + wallet + spent = 6 /\ sibling = 2
Settled == phase \in {"closed", "new"} => refund + spent = 4
Progress == (phase = "closing") ~> (phase \in {"closed", "new"})
=============================================================================
