-------------------------- MODULE Scheduler --------------------------
EXTENDS Naturals
\* Two replaceable service grants, one clerk, two turns. A committed
\* turn can complete under its original ticket after a live switch.
CONSTANTS SwapBusy, BillClerk, KeepEmpty, CancelTurn
Policies == 1..2
Builtin == 0
NoTurn == 3
VARIABLES active, spare, deciding, turn, credit, spent, work, billed, issued
vars == <<active,spare,deciding,turn,credit,spent,work,billed,issued>>

Init ==
  /\ active = 1 /\ spare = TRUE /\ deciding = 0 /\ turn = NoTurn
  /\ credit = [p \in Policies |-> 2] /\ spent = [p \in Policies |-> 0]
  /\ work = 2 /\ billed = 0 /\ issued = 0

Switch ==
  /\ spare /\ (SwapBusy \/ deciding = 0)
  /\ active' = 2 /\ spare' = FALSE
  /\ turn' = IF CancelTurn THEN NoTurn ELSE turn
  /\ UNCHANGED <<deciding,credit,spent,work,billed,issued>>

Start ==
  /\ work > 0 /\ turn = NoTurn /\ deciding = 0
  /\ active # Builtin /\ credit[active] > 0
  /\ deciding' = active
  /\ UNCHANGED <<active,spare,turn,credit,spent,work,billed,issued>>

\* A timer stop at or beyond the remaining grant discards any answer.
\* The resident dispatcher selects the pending turn immediately.
Finish(dt) ==
  /\ deciding # 0
  /\ LET p == deciding
         expired == dt >= credit[p]
         cost == IF expired THEN credit[p] ELSE dt
     IN /\ credit' = [credit EXCEPT ![p] = @ - cost]
        /\ spent' = [spent EXCEPT ![p] = @ + cost]
        /\ billed' = billed + (IF BillClerk THEN cost ELSE 0)
        /\ active' = IF expired /\ ~KeepEmpty THEN Builtin ELSE active
        /\ turn' = IF expired THEN Builtin ELSE p
  /\ deciding' = 0
  /\ issued' = issued + 1
  /\ UNCHANGED <<spare,work>>

Rescue ==
  /\ active = Builtin /\ turn = NoTurn /\ work > 0 /\ deciding = 0
  /\ turn' = Builtin
  /\ issued' = issued + 1
  /\ UNCHANGED <<active,spare,deciding,credit,spent,work,billed>>

Run ==
  /\ turn # NoTurn
  /\ work' = work - 1 /\ billed' = billed + 1 /\ turn' = NoTurn
  /\ UNCHANGED <<active,spare,deciding,credit,spent,issued>>

Next == Switch \/ Start \/ (\E dt \in 1..3 : Finish(dt)) \/ Rescue \/ Run
Spec == Init /\ [][Next]_vars
Boundary == deciding = 0 \/ deciding = active
Separate == billed + work = 2 /\ \A p \in Policies : credit[p] + spent[p] = 2
Funded == active = Builtin \/ credit[active] > 0
Preserved == issued = (2 - work) + (IF turn = NoTurn THEN 0 ELSE 1)
======================================================================
