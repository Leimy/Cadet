--------------------------- MODULE Buffer ---------------------------
EXTENDS Naturals
\* A and B are distinct live execution identities. Cache and outstanding
\* writes may survive migration. The trap lock serializes handoffs.
CONSTANTS LocalFlush, LeaveWrites, EarlyGrant, IgnoreVersion
VARIABLES owner, rev, phase, leaf, cache, writes, initiator, accepted
vars == <<owner, rev, phase, leaf, cache, writes, initiator, accepted>>
CPU == {0,1}
Init == /\ owner = 0 /\ rev = 1 /\ phase = "live" /\ leaf = {0}
        /\ cache = {} /\ writes = {} /\ initiator = 0 /\ accepted = 1
Use(c) ==
    /\ phase = "live"
    /\ cache' = cache \cup {<<c,owner,rev>>}
    /\ writes' \in {writes, writes \cup {<<c,owner,rev>>}}
    /\ UNCHANGED <<owner,rev,phase,leaf,initiator,accepted>>
Break(c,v) ==
    /\ phase = "live" /\ rev < 4
    /\ v \in 1..rev /\ v % 2 = rev % 2 /\ (v = rev \/ IgnoreVersion)
    /\ phase' = "broken" /\ initiator' = c /\ accepted' = v
    /\ leaf' = {} /\ UNCHANGED <<owner,rev,cache,writes>>
Broadcast ==
    /\ phase = "broken" /\ phase' = "drained"
    /\ cache' = IF LocalFlush THEN {x \in cache : x[1] # initiator} ELSE {}
    /\ writes' = IF LeaveWrites THEN writes ELSE {}
    /\ UNCHANGED <<owner,rev,leaf,initiator,accepted>>
Grant ==
    /\ phase = "drained" \/ (EarlyGrant /\ phase = "broken")
    /\ phase' = "live" /\ owner' = 1-owner /\ rev' = rev+1
    /\ leaf' = {1-owner} /\ UNCHANGED <<cache,writes,initiator,accepted>>
Next == Broadcast \/ Grant \/ (\E c \in CPU : Use(c) \/ (\E v \in 1..rev : Break(c,v)))
Spec == Init /\ [][Next]_vars
Exclusive == phase = "live" =>
    /\ leaf = {owner}
    /\ \A x \in (cache \cup writes) : x[2] = owner /\ x[3] = rev
Current == phase # "live" => accepted = rev
=====================================================================
