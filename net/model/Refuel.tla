---------------------------- MODULE Refuel ----------------------------
EXTENDS Naturals
\* A one-tick grant can expire on either side of a signal. One pending
\* packet belongs to this boot. The worker holds a second, two-tick
\* grant durably before issuing it. The actor uses one tick and parks.
CONSTANTS EarlyRun, RetryTwice, SkipCall, ReplaySignal, FreeHold
VARIABLES phase, pc, signals, delivered, held, spent, available, issues,
          replay, clerk, collected
vars == <<phase,pc,signals,delivered,held,spent,available,issues,
          replay,clerk,collected>>

Init ==
    /\ phase = "first" /\ pc = "signal" /\ signals = 0
    /\ held = 1 /\ spent = 0 /\ available = 2 /\ issues = 1
    /\ replay = FALSE /\ clerk = FALSE /\ delivered = FALSE /\ collected = FALSE

Expire ==
    /\ phase = "first" /\ phase' = "frozen"
    /\ signals' \in {0,1}
    /\ pc' = IF signals' = 1 THEN "after" ELSE "signal"
    /\ UNCHANGED <<held,spent,available,issues,replay,delivered,clerk,collected>>

Settle ==
    /\ phase = "frozen" /\ phase' = "empty"
    /\ spent' = 1 /\ held' = 0
    /\ UNCHANGED <<pc,signals,available,issues,replay,delivered,clerk,collected>>

Reserve ==
    /\ phase = "empty" /\ phase' = "held"
    /\ held' = 2 /\ available' = 0
    /\ UNCHANGED <<pc,signals,spent,issues,replay,delivered,clerk,collected>>

Renew ==
    /\ phase = "held" \/ (EarlyRun /\ phase = "empty")
    /\ phase' = "second" /\ issues' = issues+1
    /\ UNCHANGED <<pc,signals,held,spent,available,replay,delivered,clerk,collected>>

Resume ==
    /\ phase = "second" /\ phase' = "parked" /\ pc' = "after"
    /\ signals' = IF ReplaySignal \/ (pc = "signal" /\ ~SkipCall)
                     THEN signals+1 ELSE signals
    /\ UNCHANGED <<held,spent,available,issues,replay,delivered,clerk,collected>>

Deliver ==
    /\ signals > 0 /\ ~delivered /\ delivered' = TRUE
    /\ UNCHANGED <<phase,pc,signals,held,spent,available,issues,replay,clerk,collected>>

Collect ==
    /\ delivered /\ ~collected /\ collected' = TRUE
    /\ UNCHANGED <<phase,pc,signals,held,spent,available,issues,replay,clerk,delivered>>

Retry ==
    /\ ~replay /\ replay' = TRUE
    /\ issues' = IF RetryTwice THEN issues+1 ELSE issues
    /\ UNCHANGED <<phase,pc,signals,held,spent,available,clerk,delivered,collected>>

OtherWork ==
    /\ ~clerk /\ clerk' = TRUE
    /\ UNCHANGED <<phase,pc,signals,held,spent,available,issues,replay,delivered,collected>>

Close ==
    /\ phase = "parked" /\ collected /\ clerk /\ phase' = "closed"
    /\ spent' = 2 /\ available' = (IF FreeHold THEN 2 ELSE 1) /\ held' = 0
    /\ UNCHANGED <<pc,signals,issues,replay,delivered,clerk,collected>>

Next == Expire \/ Settle \/ Reserve \/ Renew \/ Resume \/ Deliver
        \/ Collect \/ Retry \/ OtherWork \/ Close
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Backed == issues = 1 \/ (held = 2 \/ phase = "closed")
Once == issues = (IF phase \in {"second","parked","closed"} THEN 2 ELSE 1)
Unique == signals <= 1
Conserved == spent + held + available = 3
Progress == <>(phase = "closed" /\ collected /\ clerk)
=======================================================================
