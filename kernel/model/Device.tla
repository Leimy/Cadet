----------------------------- MODULE Device ------------------------------
EXTENDS Naturals
\* One endowed constructor, one level interrupt, and two successive
\* executions in the same slot. Other actors have no device authority.
CONSTANTS LeaveSetup, Reassign, SlotOnly, DropIRQ, MintCredit, IgnoreGrant
VARIABLES setup, issuer, pinned, occupant, maps, armedBy, event, left, paid, granted
vars == <<setup, issuer, pinned, occupant, maps, armedBy, event, left, paid, granted>>

Init ==
    /\ granted \in BOOLEAN
    /\ setup = TRUE /\ issuer = FALSE /\ pinned = 0 /\ occupant = 1 /\ maps = {}
    /\ armedBy = 0 /\ event = "idle" /\ left = 0 /\ paid = 0

Provision ==
    /\ ~issuer /\ issuer' = TRUE /\ setup' = LeaveSetup
    /\ UNCHANGED <<pinned, occupant, maps, armedBy, event, left, paid>>

Bind ==
    /\ (granted \/ IgnoreGrant)
    /\ issuer /\ (pinned = 0 \/ (Reassign /\ occupant # pinned))
    /\ pinned' = occupant /\ maps' = {occupant}
    /\ UNCHANGED <<setup, issuer, occupant, armedBy, event, left, paid>>

Arm ==
    /\ pinned # 0 /\ (occupant = pinned \/ SlotOnly)
    /\ armedBy = 0 /\ event \in {"idle", "handled"}
    /\ armedBy' = occupant
    /\ UNCHANGED <<setup, issuer, pinned, occupant, maps, event, left, paid>>

\* A charge may have drained the frame before the interrupt arrives.
Interrupt ==
    /\ armedBy # 0 /\ event = "idle"
    /\ armedBy' = 0 /\ event' = IF DropIRQ THEN "lost" ELSE "latched"
    /\ left' = IF MintCredit THEN 1 ELSE left
    /\ UNCHANGED <<setup, issuer, pinned, occupant, maps, paid>>

Notify ==
    /\ event = "latched" /\ event' = "queued"
    /\ UNCHANGED <<setup, issuer, pinned, occupant, maps, armedBy, left, paid>>

Refuel ==
    /\ occupant = pinned /\ paid = 0 /\ left' = 1 /\ paid' = 1
    /\ UNCHANGED <<setup, issuer, pinned, occupant, maps, armedBy, event>>

Run ==
    /\ event = "queued" /\ occupant = pinned /\ left > 0
    /\ event' = "handled" /\ left' = left - 1
    /\ UNCHANGED <<setup, issuer, pinned, occupant, maps, armedBy, paid>>

\* An old line can still fire. The new occupant has neither the mapping
\* nor the ability to rearm. Shutdown may abandon unfinished work.
Retire ==
    /\ occupant = 1 /\ pinned = 1 /\ occupant' = 2 /\ maps' = {}
    /\ UNCHANGED <<setup, issuer, pinned, armedBy, event, left, paid>>

Next == /\ UNCHANGED granted
        /\ (Provision \/ Bind \/ Arm \/ Interrupt \/ Notify \/ Refuel \/ Run
            \/ Retire \/ ((occupant = 2 \/ ~granted) /\ UNCHANGED vars))
Spec == Init /\ [][Next]_vars /\ WF_vars(Notify /\ UNCHANGED granted)
        /\ WF_vars(Refuel /\ UNCHANGED granted) /\ WF_vars(Run /\ UNCHANGED granted)
Offline == ~granted => (pinned = 0 /\ maps = {} /\ armedBy = 0 /\ event = "idle")
Sealed == issuer => ~setup
Pinned == pinned \in {0, 1} /\ maps \subseteq {1} /\ (occupant = 2 => maps = {})
Authorized == armedBy \in {0, 1}
Latched == event # "lost"
Conserved == paid = left + (IF event = "handled" THEN 1 ELSE 0)
Delivery == (event = "latched") ~> (event = "handled" \/ occupant = 2)
=============================================================================
