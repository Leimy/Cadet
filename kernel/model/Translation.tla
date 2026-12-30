-------------------------- MODULE Translation --------------------------
EXTENDS Naturals
\* Project one ASID and one VA onto two PEs. The values distinguish
\* generations, physical pages and rights. 0 means no translation.
CONSTANTS LocalOnly, LateDetach, SkipClose
VARIABLES leaf, owner, walk, cache
vars == <<leaf, owner, walk, cache>>
CPU == {1,2}
Empty == [c \in CPU |-> 0]
Init == /\ leaf = 0 /\ owner = 0 /\ walk = Empty /\ cache = Empty

Bind ==
    /\ leaf = 0 /\ owner = 0
    /\ leaf' \in {1,2}
    /\ UNCHANGED <<owner, walk, cache>>
Enter(c) ==
    /\ owner = 0 /\ leaf # 0
    /\ owner' = c /\ walk' = [walk EXCEPT ![c] = leaf]
    /\ UNCHANGED <<leaf, cache>>
Fill(c) ==
    /\ walk[c] # 0
    /\ cache' = [cache EXCEPT ![c] = walk[c]]
    /\ UNCHANGED <<leaf, owner, walk>>
Leave ==
    /\ owner # 0 /\ owner' = 0
    /\ walk' = IF LateDetach THEN walk ELSE Empty
    /\ UNCHANGED <<leaf, cache>>
Retire(c) ==
    /\ owner = 0 /\ leaf # 0 /\ leaf' = 0
    /\ cache' = IF LocalOnly THEN [cache EXCEPT ![c] = 0] ELSE Empty
    /\ UNCHANGED <<owner, walk>>
\* Init withdraws its own setup window under the lock. A completed
\* broadcast drains previous walks. No CPU resumes this leaf.
Close ==
    /\ owner = 1 /\ leaf # 0
    /\ leaf' = 0 /\ walk' = Empty
    /\ cache' = IF SkipClose THEN cache ELSE Empty
    /\ UNCHANGED owner
Next == Bind \/ Leave \/ Close \/ (\E c \in CPU : Enter(c) \/ Fill(c) \/ Retire(c))
Spec == Init /\ [][Next]_vars
Fresh == \A c \in CPU : cache[c] = 0 \/ cache[c] = leaf
Detached == \A c \in CPU : walk[c] = 0 \/ (owner = c /\ walk[c] = leaf)
=============================================================================
