------------------------------ MODULE Seal ------------------------------
EXTENDS Naturals
\* A sealed block, two physical CPUs, two readers and one private branch.
\* Retained write translations and stores can outlive a migration.
CONSTANTS OnlyHere, SkipDrain, WritableReader, EditParent, Reopen
VARIABLES phase, leaves, buffered, readers, base, saved, forked, dirty, child
vars == <<phase, leaves, buffered, readers, base, saved, forked, dirty, child>>
CPUs == {0,1}
Keys == {0,1}
Init == /\ phase = "draft" /\ leaves = {} /\ buffered = {} /\ readers = {}
        /\ base = [k \in Keys |-> 0] /\ saved = base
        /\ forked = FALSE /\ dirty = {} /\ child = base
Write(c,k) ==
    /\ phase = "draft"
    /\ leaves' = leaves \cup {c} /\ buffered' = buffered \cup {c}
    /\ base' = [base EXCEPT ![k] = 1-@]
    /\ UNCHANGED <<phase, readers, saved, forked, dirty, child>>
Break ==
    /\ phase = "draft" /\ phase' = "broken"
    /\ UNCHANGED <<leaves, buffered, readers, base, saved, forked, dirty, child>>
Drain ==
    /\ phase = "broken" /\ phase' = "clean"
    /\ leaves' = IF OnlyHere THEN leaves \ {0} ELSE {}
    /\ buffered' = IF SkipDrain THEN buffered ELSE {}
    /\ UNCHANGED <<readers, base, saved, forked, dirty, child>>
Publish ==
    /\ phase = "clean" /\ phase' = "sealed" /\ saved' = base
    /\ UNCHANGED <<leaves, buffered, readers, base, forked, dirty, child>>
Share(c) ==
    /\ phase = "sealed" /\ readers' = readers \cup {c}
    /\ leaves' = IF WritableReader THEN leaves \cup {c} ELSE leaves
    /\ UNCHANGED <<phase, buffered, base, saved, forked, dirty, child>>
Fork ==
    /\ phase = "sealed" /\ readers # {} /\ ~forked /\ forked' = TRUE
    /\ UNCHANGED <<phase, leaves, buffered, readers, base, saved, dirty, child>>
Edit(k) ==
    /\ forked /\ dirty' = dirty \cup {k}
    /\ child' = [child EXCEPT ![k] = IF k \in dirty THEN 1-@ ELSE 1-base[k]]
    /\ base' = IF EditParent THEN child' ELSE base
    /\ UNCHANGED <<phase, leaves, buffered, readers, saved, forked>>
Replay ==
    /\ phase = "sealed" /\ Reopen /\ leaves' = {0}
    /\ UNCHANGED <<phase, buffered, readers, base, saved, forked, dirty, child>>
Next == Break \/ Drain \/ Publish \/ Fork \/ Replay
        \/ (\E c \in CPUs : Share(c) \/ (\E k \in Keys : Write(c,k)))
        \/ (\E k \in Keys : Edit(k))
Spec == Init /\ [][Next]_vars
Immutable == phase = "sealed" => base = saved /\ leaves = {} /\ buffered = {}
=============================================================================
