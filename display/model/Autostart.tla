---------------------------- MODULE Autostart ----------------------------
EXTENDS Naturals
CONSTANTS IgnoreOwner, PayMissing, ReplayGrant, Rewire
VARIABLES owner, valid, installed, left, grants, device, phase
vars == <<owner, valid, installed, left, grants, device, phase>>

\* One optional client, two units of sponsor credit. A boot samples a
\* stable plan before any shell attaches. A client has no device role.
Init == /\ owner \in BOOLEAN /\ valid \in BOOLEAN
        /\ installed = FALSE /\ left \in 0..2 /\ grants = 0
        /\ device = FALSE /\ phase = "loading"
Load == /\ phase = "loading" /\ installed' = valid
        /\ device' = (Rewire /\ valid) /\ phase' = "loaded"
        /\ UNCHANGED <<owner,valid,left,grants>>
Fund == /\ (phase = "loaded" \/ (ReplayGrant /\ phase = "ready"))
        /\ (owner \/ IgnoreOwner) /\ (installed \/ PayMissing) /\ left > 0
        /\ left' = left-1 /\ grants' = grants+1 /\ phase' = "ready"
        /\ UNCHANGED <<owner,valid,installed,device>>
Skip == /\ phase = "loaded" /\ phase' = "ready"
        /\ UNCHANGED <<owner,valid,installed,left,grants,device>>
Reboot == /\ phase = "ready" /\ phase' = "loading"
          /\ installed' = FALSE /\ device' = FALSE /\ grants' = 0
          /\ owner' \in BOOLEAN /\ valid' \in BOOLEAN /\ UNCHANGED left
Next == Load \/ Fund \/ Skip \/ Reboot
Authorized == grants > 0 => owner /\ installed
Once == grants <= 1
Isolated == ~device
==========================================================================
