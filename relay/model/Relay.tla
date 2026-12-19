-------------------------------- MODULE Relay --------------------------------
EXTENDS Naturals
CONSTANTS FollowPayer, BillWaiting, AllowLate
VARIABLES phase, inner, outer, paidA, paidB, gap, frozen, deliveries
vars == <<phase, inner, outer, paidA, paidB, gap, frozen, deliveries>>

\* At preemption A has paid one tick and both IPC edges are outstanding.
Init == /\ phase = "parked" /\ inner = "mux" /\ outer = "client"
        /\ paidA = 1 /\ paidB = 0 /\ frozen = 1 /\ gap = 0 /\ deliveries = 0

Attach == /\ phase = "parked"
          /\ phase' = "ready"
          /\ inner' = IF FollowPayer THEN "patron" ELSE inner
          /\ UNCHANGED <<outer, paidA, paidB, frozen, gap, deliveries>>

Wait == /\ phase \in {"parked", "ready"} /\ gap < 2
        /\ gap' = gap + 1
        /\ paidA' = IF BillWaiting THEN paidA + 1 ELSE paidA
        /\ UNCHANGED <<phase, inner, outer, paidB, frozen, deliveries>>

Resume == /\ phase = "ready" /\ phase' = "running"
          /\ paidB' = paidB + 1
          /\ UNCHANGED <<inner, outer, paidA, frozen, gap, deliveries>>

InnerReply == /\ phase = "running" /\ inner = "mux"
              /\ phase' = "returning" /\ inner' = "none"
              /\ UNCHANGED <<outer, paidA, paidB, frozen, gap, deliveries>>

Cancel == /\ phase \in {"parked", "ready", "running", "returning"}
          /\ phase' = "canceled" /\ inner' = "none" /\ outer' = "none"
          /\ deliveries' = deliveries + 1
          /\ UNCHANGED <<paidA, paidB, frozen, gap>>

OuterReply == /\ (phase = "returning" /\ outer = "client")
                 \/ (AllowLate /\ phase = "canceled")
              /\ phase' = "done" /\ outer' = "none"
              /\ deliveries' = deliveries + 1
              /\ UNCHANGED <<inner, paidA, paidB, frozen, gap>>

Next == Attach \/ Wait \/ Resume \/ InnerReply \/ Cancel \/ OuterReply
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Routing == /\ inner = IF phase \in {"parked", "ready", "running"} THEN "mux" ELSE "none"
           /\ outer = IF phase \in {"canceled", "done"} THEN "none" ELSE "client"
NoWaitCharge == /\ paidA = frozen
                /\ (phase \in {"parked", "ready"} => paidB = 0)
                /\ (phase \in {"running", "returning", "done"} => paidB = 1)
Once == deliveries = IF phase \in {"canceled", "done"} THEN 1 ELSE 0
Progress == <>(deliveries = 1)
===============================================================================
