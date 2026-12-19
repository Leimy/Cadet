---------------------------- MODULE ForkJoin -------------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS Width, Share, DoubleRefund, LateFinish, LateSpend, EarlyJoin
Workers == 1..Width
Budget == Width * Share
VARIABLES left, done, outstanding, root, spent, state, wakes, frozen
vars == <<left, done, outstanding, root, spent, state, wakes, frozen>>

Init == /\ left = [i \in Workers |-> Share] /\ done = {}
        /\ outstanding = Budget /\ root = 0 /\ spent = 0
        /\ state = "active" /\ wakes = 0 /\ frozen = 0

Spend(i) == /\ state = "active" /\ i \notin done /\ left[i] > 0
            /\ left' = [left EXCEPT ![i] = @ - 1]
            /\ outstanding' = outstanding - 1 /\ spent' = spent + 1
            /\ UNCHANGED <<done, root, state, wakes, frozen>>

Finish(i) ==
    /\ state = "active" /\ i \notin done
    /\ done' = done \cup {i}
    /\ root' = root + left[i] /\ outstanding' = outstanding - left[i]
    /\ left' = [left EXCEPT ![i] = 0]
    /\ IF done' = Workers \/ (EarlyJoin /\ Cardinality(done') = 2)
          THEN /\ state' = "joined" /\ wakes' = 1 /\ frozen' = spent
          ELSE UNCHANGED <<state, wakes, frozen>>
    /\ UNCHANGED spent

\* The normal transition reads no worker cell. Any leftover per-worker
\* numbers are inert once the group closes.
Cancel == /\ state = "active" /\ state' = "canceled"
          /\ root' = root + outstanding + (IF DoubleRefund THEN root ELSE 0)
          /\ outstanding' = 0 /\ wakes' = 1 /\ frozen' = spent
          /\ UNCHANGED <<left, done, spent>>

\* Deliberate faults after a cancellation, with two results already staged.
Replay == /\ LateFinish /\ state = "canceled" /\ Cardinality(done) = 2
          /\ wakes = 1 /\ wakes' = 2
          /\ UNCHANGED <<left, done, outstanding, root, spent, state, frozen>>
Steal == /\ LateSpend /\ state = "canceled" /\ Cardinality(done) = 2 /\ root > 0
         /\ spent' = spent + 1 /\ root' = root - 1
         /\ UNCHANGED <<left, done, outstanding, state, wakes, frozen>>

Next == Cancel \/ Replay \/ Steal \/ (\E i \in Workers: Spend(i) \/ Finish(i))
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)

\* Summation is an oracle for verification only.
RECURSIVE SumLeft(_)
SumLeft(i) == IF i = 0 THEN 0 ELSE left[i] + SumLeft(i - 1)
AllResults == (state = "joined") = (done = Workers)
Conserved == root + spent + outstanding = Budget
Accurate == outstanding = (IF state = "active" THEN SumLeft(Width) ELSE 0)
Once == wakes = (IF state = "active" THEN 0 ELSE 1)
Frozen == state # "active" => spent = frozen
Progress == <>(wakes = 1)
=============================================================================
