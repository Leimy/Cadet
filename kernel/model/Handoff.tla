---------------------------- MODULE Handoff ----------------------------
EXTENDS Naturals
CONSTANTS IgnoreBoot, SkipReset, SkipPark, PromoteEarly, RetryAgain, OverwriteGood
VARIABLES banks, saved, phase, good, slot, boot, source, before, parked, reset, failures
vars == <<banks, saved, phase, good, slot, boot, source, before, parked, reset, failures>>
CPUs == {1,2}
Init ==
    /\ banks = <<1,0>> /\ saved = 1
    /\ phase = "live" /\ boot = 0 /\ good = 1 /\ slot = 1
    /\ source = 0 /\ before = 1 /\ parked = {} /\ reset = FALSE /\ failures = 0
Select ==
    /\ phase = "live" /\ boot < 3 /\ phase' = "drain"
    /\ source' \in 0..boot /\ (source' = boot \/ IgnoreBoot)
    /\ before' = good /\ slot' = 3 - good
    /\ saved' = banks[good] /\ UNCHANGED banks
    /\ good' = IF PromoteEarly THEN slot' ELSE good
    /\ UNCHANGED <<boot, parked, reset, failures>>
Drain ==
    /\ phase = "drain" /\ phase' = "parking" /\ reset' = ~SkipReset
    /\ UNCHANGED <<banks, saved, good, slot, boot, source, before, parked, failures>>
Park ==
    /\ phase = "parking" /\ parked # CPUs
    /\ \E c \in CPUs \ parked : parked' = parked \cup {c}
    /\ UNCHANGED <<banks, saved, phase, good, slot, boot, source, before, reset, failures>>
Copy ==
    /\ phase = "parking" /\ (parked = CPUs \/ SkipPark)
    /\ phase' = "probe"
    /\ banks' = [banks EXCEPT ![IF OverwriteGood THEN good ELSE slot] = boot + 2]
    /\ UNCHANGED saved
    /\ UNCHANGED <<good, slot, boot, source, before, parked, reset, failures>>
Fail ==
    /\ phase = "probe"
    /\ phase' = IF failures = 0 \/ RetryAgain THEN "probe" ELSE "halt"
    /\ slot' = good /\ failures' = failures + 1
    /\ UNCHANGED <<banks, saved, good, boot, source, before, parked, reset>>
Ack ==
    /\ phase = "probe" /\ phase' = "live" /\ boot' = boot + 1
    /\ good' = slot /\ parked' = {} /\ reset' = FALSE /\ failures' = 0
    /\ UNCHANGED <<banks, saved, source, before, slot>>
End == /\ (phase = "halt" \/ (phase = "live" /\ boot = 3))
       /\ UNCHANGED vars
Next == Select \/ Drain \/ Park \/ Copy \/ Fail \/ Ack \/ End
Spec == Init /\ [][Next]_vars
Current == phase # "live" => source = boot
Quiescent == phase = "probe" => reset /\ parked = CPUs
Preserved == phase # "live" => banks[before] = saved /\ saved # 0
LastGood == phase # "live" => good = before
Once == phase = "probe" => failures <= 1 /\ (failures = 1 => slot = before)
=============================================================================
