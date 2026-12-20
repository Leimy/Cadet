--------------------------- MODULE Deadline --------------------------
EXTENDS Naturals
\* Three decisions. The primary can hit the per-call bound with credit
\* left. The standby has a shorter grant than its own per-call bound.
CONSTANTS Overcharge, LateAnswer, SkipStandby, ChargeWait
Policies == 1..2
Cap(p) == IF p = 1 THEN 5 ELSE 2
Limit(p) == IF p = 1 THEN 2 ELSE 3
Min(a,b) == IF a < b THEN a ELSE b
Resident == 0
Pending == 3

VARIABLES active, chosen, paid, due, retired, turns, clerk
vars == <<active,chosen,paid,due,retired,turns,clerk>>
Init ==
  /\ active = 1 /\ chosen = Pending
  /\ paid = [p \in Policies |-> 0] /\ due = paid
  /\ retired = {} /\ turns = 0 /\ clerk = 0

\* A failed call retries the very same pending decision, without issuing
\* a clerk turn. elapsed includes any delay delivering the timer.
Decide(elapsed) ==
  /\ turns < 3 /\ chosen = Pending /\ active \in Policies
  /\ LET p == active
         left == Cap(p) - paid[p]
         bound == Min(left,Limit(p))
         miss == elapsed >= bound
         next == IF p = 1 /\ ~SkipStandby THEN 2 ELSE Resident
     IN /\ paid' = [paid EXCEPT ![p] = @ + Min(elapsed,IF Overcharge THEN left ELSE bound)]
        /\ due' = [due EXCEPT ![p] = @ + Min(Min(elapsed,Limit(p)),Cap(p) - @)]
        /\ active' = IF miss THEN next ELSE p
        /\ retired' = IF miss THEN retired \cup {p} ELSE retired
        /\ chosen' = IF miss /\ ~LateAnswer THEN Pending ELSE p
        /\ clerk' = IF miss /\ ChargeWait THEN clerk+1 ELSE clerk
  /\ UNCHANGED turns

Fallback ==
  /\ turns < 3 /\ chosen = Pending /\ active = Resident
  /\ chosen' = Resident
  /\ UNCHANGED <<active,paid,due,retired,turns,clerk>>

Run ==
  /\ chosen # Pending
  /\ turns' = turns+1 /\ clerk' = clerk+1 /\ chosen' = Pending
  /\ UNCHANGED <<active,paid,due,retired>>

Next == (\E dt \in 1..5 : Decide(dt)) \/ Fallback \/ Run
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Capped == paid = due /\ \A p \in Policies : paid[p] <= Cap(p)
FreshChoice == chosen = Pending \/ chosen = active
Order == CASE active = 1 -> retired = {}
           [] active = 2 -> retired = {1}
           [] OTHER -> retired = Policies
Separate == clerk = turns
Complete == <>(turns = 3)
======================================================================
