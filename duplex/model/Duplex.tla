------------------------------ MODULE Duplex ------------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS Overwrite, EarlyRefund, Duplicate, IgnoreKey
VARIABLES key, phase, winners, tried, root, held, paid, wake, used
vars == <<key, phase, winners, tried, root, held, paid, wake, used>>

\* One of the two ticks is spent on each request. Only CPU 0 writes money.
Init == /\ key = 1 /\ phase = "running" /\ winners = {} /\ tried = FALSE
        /\ root = 2 /\ held = 2 /\ paid = 0 /\ wake = 0 /\ used = 0

\* Cancellation can happen even before CPU 1 reaches its reply syscall.
Cancel == /\ ~tried /\ tried' = TRUE
          /\ winners' = IF winners = {} \/ Overwrite
                         THEN winners \cup {"cancel"} ELSE winners
          /\ IF EarlyRefund /\ winners = {}
                THEN /\ root' = root + held /\ held' = 0
                ELSE UNCHANGED <<root, held>>
          /\ UNCHANGED <<key, phase, paid, wake, used>>

Stop == /\ phase = "running" /\ phase' = "stopped"
        /\ UNCHANGED <<key, winners, tried, root, held, paid, wake, used>>
Reply == /\ phase = "stopped" /\ phase' = "decided"
         /\ winners' = IF winners = {} THEN {"reply"} ELSE winners
         /\ UNCHANGED <<key, tried, root, held, paid, wake, used>>
Publish == /\ phase = "decided" /\ phase' = "reported"
           /\ UNCHANGED <<key, winners, tried, root, held, paid, wake, used>>

\* A duplicate after settlement and an old report during the next call
\* must both stutter. Old reports may arrive before the current report.
Collect(k) ==
    /\ ((phase = "reported" /\ k = key)
        \/ (IgnoreKey /\ k < key /\ phase # "settled")
        \/ (Duplicate /\ phase = "settled" /\ wake = key))
    /\ phase' = "settled" /\ used' = k /\ wake' = wake + 1
    /\ root' = root + 1 /\ held' = 0 /\ paid' = paid + 1
    /\ UNCHANGED <<key, winners, tried>>

Reuse == /\ phase = "settled" /\ key = 1 /\ tried
         /\ key' = 2 /\ phase' = "running" /\ winners' = {} /\ tried' = FALSE
         /\ root' = root - 2 /\ held' = 2
         /\ UNCHANGED <<paid, wake, used>>

Next == Cancel \/ Stop \/ Reply \/ Publish \/ Reuse \/ (\E k \in 1..key: Collect(k))
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Unique == Cardinality(winners) <= 1
Reserved == phase # "settled" => held = 2
Fresh == phase = "settled" => used = key
Once == wake = (IF phase = "settled" THEN key ELSE key - 1)
Conserved == root + held + paid = 4
Terminal == phase = "settled" => Cardinality(winners) = 1
Progress == <>(wake = 2)
==========================================================================
