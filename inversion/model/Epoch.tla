------------------------------ MODULE Epoch ----------------------------
EXTENDS Naturals
CONSTANTS IgnoreTag, Wrap, KillTimer, LoseLive
VARIABLES state, epoch, serial, actor, timer, charged, result, intact
vars == <<state, epoch, serial, actor, timer, charged, result, intact>>

\* Start immediately after CPU 3 has sent one notice targeting slice 1.
\* serial is unbounded in the specification and counts dispatches. A tiny
\* epoch space makes an accidental wrap back to the old tag observable.
Limit == 3
Init == /\ state = "running" /\ epoch = 1 /\ serial = 1 /\ actor = 1
        /\ timer = 1 /\ charged = 0 /\ result = "pending" /\ intact = TRUE

Stop == /\ state = "running" /\ result = "pending"
        /\ state' = "idle" /\ actor' = 0 /\ timer' = 0
        /\ charged' = charged + 1
        /\ UNCHANGED <<epoch,serial,result,intact>>

Start(i) == /\ state = "idle" /\ result = "pending"
            /\ epoch < Limit \/ (Wrap /\ serial = Limit)
            /\ epoch' = IF epoch = Limit THEN 1 ELSE epoch + 1
            /\ serial' = serial + 1 /\ state' = "running"
            /\ actor' = i /\ timer' = serial + 1
            /\ UNCHANGED <<charged,result,intact>>

\* Matching stops return to policy. A stale notice may only be acknowledged.
\* Compare with logical dispatch identity, independently of the hardware tag.
Deliver == /\ result = "pending"
           /\ LET match == state = "running" /\ (epoch = 1 \/ IgnoreTag) /\ ~LoseLive
                  live == state = "running" /\ serial = 1
              IN /\ result' = IF match THEN "policy" ELSE "ack"
                 /\ state' = IF match THEN "idle" ELSE state
                 /\ actor' = IF match THEN 0 ELSE actor
                 /\ timer' = IF match \/ KillTimer THEN 0 ELSE timer
                 /\ charged' = IF match THEN charged + 1 ELSE charged
                 /\ intact' = IF live THEN result' = "policy"
                              ELSE result' = "ack" /\ timer' = timer
                                   /\ actor' = actor /\ charged' = charged
                                   /\ state' = state
           /\ UNCHANGED <<epoch,serial>>

Next == Stop \/ Deliver \/ (\E i \in {1,2,4}: Start(i))
Spec == Init /\ [][Next]_vars /\ WF_vars(Deliver)
CorrectDelivery == intact
Progress == <>(result # "pending")
=========================================================================
