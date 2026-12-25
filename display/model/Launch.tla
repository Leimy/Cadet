----------------------------- MODULE Launch -----------------------------
EXTENDS Naturals
CONSTANTS Mix, IgnoreEdit, PinEarly
VARIABLES current, snapshot, pin, lastGood, running, invalid
vars == <<current, snapshot, pin, lastGood, running, invalid>>

\* Each revision represents a complete binding + object selection.
\* 1 and 2 are different valid builds, 3 is stale, 4 fails ELF decoding.
Init == /\ current = 1 /\ snapshot = 0 /\ pin = 0 /\ lastGood = 0
        /\ running = 0 /\ invalid = FALSE
Edit == /\ current' \in 1..4
        /\ UNCHANGED <<snapshot,pin,lastGood,running,invalid>>
Begin == /\ running = 0 /\ snapshot = 0 /\ snapshot' = current
         /\ UNCHANGED <<current,pin,lastGood,running,invalid>>
Finish ==
    LET image == IF Mix THEN current ELSE snapshot
        accept == image # 4 /\ (IgnoreEdit \/ snapshot # 3)
    IN  /\ snapshot # 0
        /\ running' = IF accept THEN image ELSE 0
        /\ lastGood' = IF accept THEN snapshot ELSE lastGood
        /\ pin' = IF accept \/ PinEarly THEN image ELSE pin
        /\ invalid' = (accept /\ (snapshot = 3 \/ snapshot # image))
        /\ snapshot' = 0 /\ UNCHANGED current
Stop == /\ running # 0 /\ running' = 0
        /\ UNCHANGED <<current,snapshot,pin,lastGood,invalid>>
Restart == /\ running = 0 /\ snapshot = 0 /\ pin # 0 /\ running' = pin
           /\ UNCHANGED <<current,snapshot,pin,lastGood,invalid>>
Next == Edit \/ Begin \/ Finish \/ Stop \/ Restart
Consistent == ~invalid
Replay == pin = lastGood /\ running \in {0,lastGood}
=========================================================================
