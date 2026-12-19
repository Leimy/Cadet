-------------------------------- MODULE Tail --------------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS CopyReply, CancelMux, IgnoreEpoch, ReopenClosed
VARIABLES movedFirst, gen, holders, b, outcome, used, wakes
vars == <<movedFirst, gen, holders, b, outcome, used, wakes>>

\* A's first request is already at the mux. A may reuse its cell once.
Init == /\ movedFirst = FALSE /\ gen = 1 /\ holders = {"mux"} /\ b = "waiting"
        /\ outcome = "pending" /\ used = 0 /\ wakes = 0

Move == /\ holders = {"mux"}
        /\ movedFirst' = (movedFirst \/ gen = 1)
        /\ holders' = IF CopyReply THEN {"mux", "compiler"} ELSE {"compiler"}
        /\ UNCHANGED <<gen, b, outcome, used, wakes>>

StartB == /\ b = "waiting" /\ "mux" \notin holders
          /\ b' = "serving"
          /\ UNCHANGED <<movedFirst, gen, holders, outcome, used, wakes>>

FinishB == /\ b = "serving" /\ b' = "done"
           /\ UNCHANGED <<movedFirst, gen, holders, outcome, used, wakes>>

\* A's callback can cancel on either side of the move. Only the compiler
\* replies in this protocol. Rejected operations are stuttering steps.
Complete(op, ticket) ==
    /\ (ticket = gen \/ (IgnoreEpoch /\ movedFirst /\ op = "reply"))
    /\ (outcome = "pending" \/ (ReopenClosed /\ wakes = gen))
    /\ (op = "cancel" \/ "compiler" \in holders)
    /\ outcome' = op /\ used' = ticket /\ wakes' = wakes + 1
    /\ holders' = {}
    /\ b' = IF CancelMux /\ b = "serving" /\ op = "cancel" THEN "lost" ELSE b
    /\ UNCHANGED <<movedFirst, gen>>

Reuse == /\ gen = 1 /\ outcome # "pending" /\ b = "done"
         /\ gen' = 2 /\ holders' = {"mux"}
         /\ outcome' = "pending" /\ used' = 0
         /\ UNCHANGED <<movedFirst, b, wakes>>

Next == Move \/ StartB \/ FinishB \/ Reuse
        \/ \E op \in {"reply", "cancel"}, ticket \in 1..gen : Complete(op, ticket)
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)

OneHolder == Cardinality(holders) = (IF outcome = "pending" THEN 1 ELSE 0)
Isolation == b # "lost"
Fresh == outcome = "pending" \/ used = gen
Once == wakes = (IF outcome = "pending" THEN gen - 1 ELSE gen)
Progress == <>(b = "done" /\ wakes = 2)
=============================================================================
