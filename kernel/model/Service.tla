---------------------------- MODULE Service ----------------------------
EXTENDS Naturals, Sequences
\* Project two CPUs onto one synchronous driver and one independent turn.
\* Each byte stands for one charged interval. Other work can interleave.
CONSTANTS EarlyRetry, ChargeOther, ReplayByte, DropSignal
VARIABLES running, left, spent, window, cursor, output, other, done, wait
vars == <<running, left, spent, window, cursor, output, other, done, wait>>

Init ==
    /\ running = FALSE /\ left = 2 /\ spent = 0 /\ window = 0
    /\ cursor = 0 /\ output = <<>> /\ other = 1 /\ done = FALSE
    /\ wait = "checked"

\* Run rejects an empty grant before the deadline (a stuttering step).
Run ==
    /\ ~running /\ cursor < 3 /\ (left > 0 \/ EarlyRetry)
    /\ running' = TRUE
    /\ UNCHANGED <<left, spent, window, cursor, output, other, done, wait>>

Write ==
    /\ running /\ left > 0
    /\ output' = output \o <<cursor>>
    /\ cursor' = cursor + 1
    /\ left' = left - 1 /\ spent' = spent + 1
    /\ running' = (left' > 0 /\ cursor' < 3)
    /\ other' = IF ChargeOther THEN other - 1 ELSE other
    /\ UNCHANGED <<window, done, wait>>

\* One deadline separates two windows, preserving the stopped frame.
Renew ==
    /\ window = 0 /\ left = 0 /\ ~running
    /\ window' = 1 /\ left' = 2 /\ spent' = 0
    /\ cursor' = IF ReplayByte THEN 0 ELSE cursor
    /\ UNCHANGED <<output, other, running, done, wait>>

Worker ==
    /\ other = 1 /\ ~done
    /\ other' = 0 /\ done' = TRUE
    /\ wait' = IF DropSignal /\ wait = "checked" /\ left = 0
                  THEN wait ELSE "notified"
    /\ UNCHANGED <<running, left, spent, window, cursor, output>>

\* After an empty read, either consume a latched notification or commit
\* the interrupt wait. A notification after Park wakes the waiting PE.
Park ==
    /\ wait \in {"checked", "notified"}
    /\ wait' = IF wait = "notified" THEN "observed" ELSE "asleep"
    /\ UNCHANGED <<running, left, spent, window, cursor, output, other, done>>

Next == Run \/ Write \/ Renew \/ Worker \/ Park
        \/ (done /\ cursor = 3 /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Worker) /\ WF_vars(Renew)
        /\ WF_vars(Run) /\ WF_vars(Write) /\ WF_vars(Park)
Eligible == running => left > 0
Bounded == left + spent = 2
Independent == other = (IF done THEN 0 ELSE 1) /\ (~done => ENABLED Worker)
Prefix == output = [i \in 1..cursor |-> i - 1]
NoLostWake == done => wait \in {"notified", "observed"}
Completion == <>(done /\ cursor = 3 /\ wait = "observed")
========================================================================
