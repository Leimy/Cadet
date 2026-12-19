----------------------------- MODULE Cleanup -----------------------------
EXTENDS Naturals
CONSTANTS ResetMux, BillB
VARIABLES a, b, held, paid, refund, balance, work
vars == <<a, b, held, paid, refund, balance, work>>

\* Both requests accepted. A has two ticks set aside. B needs two ticks.
Init == /\ a = "working" /\ b = "parked"
        /\ held = 2 /\ paid = 0 /\ refund = 0
        /\ balance = 2 /\ work = 0

InnerReply == /\ a = "working" /\ a' = "returning"
              /\ UNCHANGED <<b, held, paid, refund, balance, work>>

OuterReply == /\ a = "returning" /\ a' = "replied"
              /\ refund' = held /\ held' = 0
              /\ UNCHANGED <<b, paid, balance, work>>

Cancel == /\ a \in {"working", "returning"} /\ a' = "cleanup"
          /\ b' = IF ResetMux THEN "lost" ELSE b
          /\ UNCHANGED <<held, paid, refund, balance, work>>

\* Finish early or take another tick, with forced quarantine at the cap.
Release == /\ a = "cleanup" /\ a' = "released"
           /\ refund' = held /\ held' = 0
           /\ UNCHANGED <<b, paid, balance, work>>

Tick == /\ a = "cleanup" /\ held > 0
        /\ a' = IF held = 1 THEN "quarantined" ELSE a
        /\ held' = held - 1 /\ paid' = paid + 1
        /\ balance' = IF BillB THEN balance - 1 ELSE balance
        /\ UNCHANGED <<b, refund, work>>

ServeB == /\ a \notin {"working", "returning"}
          /\ b \in {"parked", "returning"} /\ balance > 0
          /\ b' = IF b = "parked" THEN "returning" ELSE "replied"
          /\ balance' = balance - 1 /\ work' = work + 1
          /\ UNCHANGED <<a, held, paid, refund>>

Next == InnerReply \/ OuterReply \/ Cancel \/ Release \/ Tick \/ ServeB
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Retained == b # "lost"
Independent == balance + work = 2
Conserved == held + paid + refund = 2 /\ (a = "quarantined" => paid = 2)
Progress == <>(b = "replied" /\ held = 0)
=============================================================================
