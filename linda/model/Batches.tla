--------------------------- MODULE Batches ---------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS SplitWrite, TrustPacket, RepeatWrite
\* Four tickets are held by a peer. Its first result packet commits,
\* then the peer dies. A held packet can arrive on either side of a
\* move. The survivor moves only rows that are still unfinished.
Keys == 1..4
First == {1,2}
Tail == {3,4}
VARIABLES phase, done, moved, cursor, stale
Init == /\ phase = "held" /\ done = {} /\ moved = {}
        /\ cursor = 4 /\ stale = FALSE
Publish(packet, old) ==
    LET winners == (packet \ done) \ (IF old /\ ~TrustPacket THEN moved ELSE {})
        bad == old /\ (winners \cap moved) # {}
    IN /\ done' = done \cup winners
       /\ stale' = (stale \/ bad)
       /\ cursor' = cursor + Cardinality(IF RepeatWrite THEN packet ELSE winners)
       /\ UNCHANGED moved
FirstCommit ==
    /\ phase = "held" /\ phase' = "lost"
    /\ Publish(IF SplitWrite THEN {1} ELSE First, TRUE)
Retry == /\ phase # "held" /\ Publish(First, TRUE) /\ UNCHANGED phase
Delayed == /\ phase # "held" /\ Publish(Tail, TRUE) /\ UNCHANGED phase
Move == /\ phase = "lost" /\ phase' = "moved"
        /\ moved' = Keys \ done
        /\ cursor' = cursor + Cardinality(moved')
        /\ UNCHANGED <<done, stale>>
Recover == /\ phase = "moved" /\ Publish(moved, FALSE) /\ UNCHANGED phase
Next == FirstCommit \/ Retry \/ Delayed \/ Move \/ Recover
Atomic == phase = "held" \/ First \subseteq done
Fenced == ~stale
Once == cursor = 4 + Cardinality(moved) + Cardinality(done)
======================================================================
