----------------------------- MODULE WebEnv -----------------------------
EXTENDS Naturals
\* Two independent selectors. A complete REPL record contains both
\* versions of heading and the choice of which one to install.
CONSTANTS EarlyInstall, ForgetSelection, LeakEdit, ReplayPublish
VARIABLES disk, pending, live, site, phase
vars == <<disk, pending, live, site, phase>>
Load(r) == IF r.child THEN r.fork ELSE r.parent
Init == /\ disk = [parent |-> 1, fork |-> 1, child |-> FALSE]
        /\ live = 1 /\ site = 1 /\ pending = disk /\ phase = "ready"
Stage ==
    /\ phase = "ready" /\ phase' = "staged"
    /\ pending' \in {[disk EXCEPT !.child = ~@], [disk EXCEPT !.fork = 2]}
    /\ live' = IF EarlyInstall THEN Load(pending') ELSE live
    /\ UNCHANGED <<disk, site>>
Commit ==
    /\ phase = "staged" /\ phase' = "committed"
    /\ disk' = IF LeakEdit THEN [pending EXCEPT !.parent = pending.fork] ELSE pending
    /\ UNCHANGED <<pending, live, site>>
Install ==
    /\ phase = "committed" /\ phase' = "ready"
    /\ live' = Load(disk)
    /\ UNCHANGED <<disk, pending, site>>
Crash ==
    /\ phase' = "down" /\ live' = 0 /\ pending' = disk
    /\ UNCHANGED <<disk, site>>
Boot ==
    /\ phase = "down" /\ phase' = "ready"
    /\ live' = IF ForgetSelection THEN disk.parent ELSE Load(disk)
    /\ site' = IF ReplayPublish THEN live' ELSE site
    /\ UNCHANGED <<disk, pending>>
Next == Stage \/ Commit \/ Install \/ Crash \/ Boot
Spec == Init /\ [][Next]_vars
Selected == phase \in {"ready", "staged"} => live = Load(disk)
Isolated == disk.parent = 1 /\ site = 1
=========================================================================
