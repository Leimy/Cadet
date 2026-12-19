------------------------------- MODULE Dma --------------------------------
\* One fixed actor, one device, one potentially outstanding write. A pool
\* write can already have been translated when the CPU revokes the grant.
CONSTANTS Bypass, EarlyReuse, KeepBar, StaleIRQ, SkipCheck
VARIABLES phase, platform, bar, pinned, pending, damaged, stale
vars == <<phase, platform, bar, pinned, pending, damaged, stale>>

Init == /\ phase = "cold" /\ platform \in BOOLEAN
        /\ bar = FALSE /\ pinned = TRUE /\ pending = "none"
        /\ damaged = "none" /\ stale = FALSE

Bind == /\ phase = "cold" /\ (platform \/ SkipCheck)
        /\ phase' = "live" /\ bar' = TRUE
        /\ UNCHANGED <<platform, pinned, pending, damaged, stale>>

\* Any descriptor is possible. An unmapped address faults before reaching
\* memory. Bypass models a device outside the translation boundary.
Issue == /\ bar /\ pending = "none"
         /\ pending' \in IF Bypass THEN {"pool", "kernel"} ELSE {"pool", "fault"}
         /\ UNCHANGED <<phase, platform, bar, pinned, damaged, stale>>

Revoke == /\ phase = "live" /\ phase' = "retired"
          /\ bar' = KeepBar /\ pinned' = ~EarlyReuse
          /\ UNCHANGED <<platform, pending, damaged, stale>>

Complete == /\ pending # "none" /\ pending' = "none"
            /\ damaged' = IF pending = "kernel" THEN "kernel"
                          ELSE IF pending = "pool" /\ ~pinned THEN "reused"
                          ELSE damaged
            /\ UNCHANGED <<phase, platform, bar, pinned, stale>>

\* A former holder tries to rearm the interrupt after retirement.
Rearm == /\ phase = "retired" /\ stale' = StaleIRQ
         /\ UNCHANGED <<phase, platform, bar, pinned, pending, damaged>>

Next == Bind \/ Issue \/ Complete \/ Revoke \/ Rearm
Spec == Init /\ [][Next]_vars
Provisioned == phase = "cold" \/ platform
Confined == damaged # "kernel"
NoReuse == damaged # "reused"
Withdrawn == bar = (phase = "live")
NoStaleIRQ == ~stale
============================================================================
