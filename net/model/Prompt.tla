-------------------------- MODULE Prompt --------------------------
EXTENDS Naturals
CONSTANTS OldReply, Refill
\* One outstanding line. The output page can retain the previous reply
\* through dispatch and any number of intermediate storage exchanges.
VARIABLES line, page, phase, left, spent
vars == <<line, page, phase, left, spent>>
Limit == 3
Init == /\ line = 0 /\ page = 0 /\ phase = "idle"
        /\ left = 0 /\ spent = 0
Submit == /\ phase = "idle" /\ line < 3
          /\ phase' = "busy" /\ line' = line + 1
          /\ left' = Limit /\ spent' = 0 /\ UNCHANGED page
Slice == /\ phase = "busy" /\ left > 0
         /\ \E cost \in 1..left :
              /\ spent' = spent + cost
              /\ left' = IF Refill THEN Limit ELSE left - cost
         /\ page' \in {page, line}
         /\ phase' = IF page' = line \/ OldReply THEN "idle"
                     ELSE IF left' = 0 THEN "stopped" ELSE "busy"
         /\ UNCHANGED line
Next == Submit \/ Slice \/ UNCHANGED vars
Spec == Init /\ [][Next]_vars
Matched == phase = "idle" => line = page
Bounded == spent <= Limit
====================================================================
