------------------------------- MODULE Shared -------------------------------
EXTENDS Naturals
CONSTANTS IgnoreRevision, ForgetMarker
VARIABLES rev, present, cut, inherited, stale
vars == <<rev, present, cut, inherited, stale>>

\* One key, two clients. Zero means never written. A fork of an absent
\* key records the Space cut even though it inherited no value.
Init == /\ rev = 0 /\ present = FALSE /\ stale = FALSE
        /\ cut = [i \in 1..2 |-> 0] /\ inherited = [i \in 1..2 |-> FALSE]

Fork(i) == /\ cut' = [cut EXCEPT ![i] = rev]
           /\ inherited' = [inherited EXCEPT ![i] = present]
           /\ UNCHANGED <<rev, present, stale>>

Commit(i, put) ==
    /\ rev < 4
    /\ IF inherited[i]
          THEN present /\ (IgnoreRevision \/ rev = cut[i])
          ELSE put /\ ~present /\ (ForgetMarker \/ rev <= cut[i])
    /\ rev' = rev + 1 /\ present' = put
    /\ stale' = (rev > cut[i])
    /\ UNCHANGED <<cut, inherited>>

Next == \E i \in 1..2 : Fork(i) \/ Commit(i, TRUE) \/ Commit(i, FALSE)
Fresh == ~stale
=============================================================================
