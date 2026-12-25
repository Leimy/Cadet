---------------------------- MODULE Trial ----------------------------
EXTENDS Naturals
CONSTANTS KeepTicket, SkipCheck
VARIABLES ticket, valid, phase, tries
vars == <<ticket, valid, phase, tries>>
Init == /\ ticket = TRUE /\ valid \in BOOLEAN
        /\ phase = "boot" /\ tries = 0
Claim == /\ phase = "boot" /\ ticket
         /\ ticket' = KeepTicket /\ phase' = "checking"
         /\ UNCHANGED <<valid,tries>>
Try == /\ phase = "checking" /\ (valid \/ SkipCheck)
       /\ phase' = "trial" /\ tries' = tries+1
       /\ UNCHANGED <<ticket,valid>>
Default == /\ ((phase = "boot" /\ ~ticket) \/ (phase = "checking" /\ ~valid))
           /\ phase' = "parent" /\ UNCHANGED <<ticket,valid,tries>>
Crash == /\ phase \in {"checking","trial","parent"}
         /\ phase' = "boot" /\ UNCHANGED <<ticket,valid,tries>>
Next == Claim \/ Try \/ Default \/ Crash
Once == tries <= 1
Checked == phase = "trial" => valid
=======================================================================
