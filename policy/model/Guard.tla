---------------------------- MODULE Guard ----------------------------
EXTENDS Naturals
CONSTANTS Renew, Late, BillParent, Refund
Grant == 3
VARIABLES owner, credit, phase, lateCommit, saved, held, bit
vars == <<owner,credit,phase,lateCommit,saved,held,bit>>

\* One preempted compiler still holds the client's grant. The current
\* dispatch endpoint has a single dormant successor. No replenishment.
Init == /\ owner = 0 /\ credit = Grant /\ phase = "control"
        /\ lateCommit = FALSE /\ saved = 0 /\ held = TRUE /\ bit = 0

\* The service ran or timed out while the supervisor was blocked.
Service ==
    /\ phase = "blocked"
    /\ phase' = "control"
    /\ credit' = IF BillParent THEN credit - 1 ELSE credit
    /\ UNCHANGED <<owner,lateCommit,saved,held,bit>>

\* A trap is a sample at entry. elapsed includes at least one tick.
\* At the deadline either the timer or the supervisor's SVC may enter first.
Trap(op, elapsed) ==
    /\ phase = "control"
    /\ op = "irq" => elapsed >= credit
    /\ bit' = 1 - bit
    /\ IF elapsed >= credit
          THEN IF Late /\ op = "dispatch"
                  THEN /\ phase' = "done" /\ lateCommit' = TRUE
                       /\ UNCHANGED <<owner,credit,saved,held>>
                  ELSE /\ owner' = owner + 1
                       /\ phase' = IF owner = 0 THEN "control" ELSE "stopped"
                       /\ credit' = IF owner = 0 THEN Grant ELSE 0
                       /\ held' = (held /\ ~Refund)
                       /\ saved' = 0 /\ UNCHANGED lateCommit
          ELSE /\ credit' = IF Renew /\ op = "poll" THEN Grant ELSE credit - elapsed
               /\ phase' = CASE op = "call" -> "blocked"
                              [] op = "dispatch" -> "done"
                              [] OTHER -> "control"
               /\ saved' = IF op = "call" THEN credit - elapsed ELSE 0
               /\ UNCHANGED <<owner,held,lateCommit>>

Next == Service \/ (\E op \in {"irq","poll","call","dispatch"}, d \in 1..Grant : Trap(op,d))
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Fresh == ~lateCommit
Independent == saved > 0 => credit = saved
NoRefund == held
Terminal == (phase = "stopped") = (owner = 2)
BoundedChain == <>(phase \in {"done","stopped"})
======================================================================
