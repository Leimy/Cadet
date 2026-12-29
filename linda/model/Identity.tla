-------------------------- MODULE Identity --------------------------
EXTENDS Naturals
\* 0 means absent. Two candidate public identities, one immutable name.
\* Successful flush + authenticated read precede exclusive publication.
CONSTANT Replace
VARIABLES disk, first, staged, mounted, valid, unlock
vars == <<disk, first, staged, mounted, valid, unlock>>
Init == /\ disk = 0 /\ first = 0 /\ staged = 0 /\ mounted = 0
        /\ valid = TRUE /\ unlock = TRUE
Prepare ==
    /\ disk = 0 \/ Replace
    /\ staged = 0 /\ mounted = 0 /\ unlock
    /\ staged' \in {1,2}
    /\ UNCHANGED <<disk, first, mounted, valid, unlock>>
Publish ==
    /\ staged # 0 /\ unlock /\ (disk = 0 \/ Replace)
    /\ disk' = staged /\ first' = IF first = 0 THEN staged ELSE first
    /\ staged' = 0 /\ valid' = TRUE
    /\ UNCHANGED <<mounted, unlock>>
Reboot ==
    /\ mounted' = 0 /\ staged' = 0 /\ unlock' \in BOOLEAN
    /\ UNCHANGED <<disk, first, valid>>
Damage ==
    /\ disk # 0 /\ mounted = 0 /\ valid' = FALSE
    /\ UNCHANGED <<disk, first, staged, mounted, unlock>>
Open ==
    /\ mounted = 0 /\ staged = 0 /\ disk # 0 /\ valid /\ unlock
    /\ mounted' = disk
    /\ UNCHANGED <<disk, first, staged, valid, unlock>>
Next == Prepare \/ Publish \/ Reboot \/ Damage \/ Open
Stable == disk = first
Authorized == mounted = 0 \/ (mounted = first /\ valid /\ unlock)
====================================================================
