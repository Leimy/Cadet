---------------------------- MODULE Carrier ----------------------------
EXTENDS Integers, Sequences
\* Two consecutive two-piece frames on a single direction of the LAN.
\* Receive any available piece, including repeats of earlier traffic.
\* Loss permits indefinite stuttering. No assumption of eventual delivery.
CONSTANTS AcceptOldPiece, CountCopy, KeepPrefix
VARIABLES frames, held
vars == <<frames, held>>
empty == [p \in 0..1 |-> -1]

Init == /\ frames = <<>>
        /\ held = empty

Receive(i, p) ==
    LET current == Len(frames)
        updated == [held EXCEPT ![p] = i]
        done == \/ \A j \in 0..1 : updated[j] # -1
                \/ (CountCopy /\ held[p] # -1)
    IN /\ current < 2
       /\ i <= current
       /\ i = current \/ AcceptOldPiece
       /\ IF done
          THEN /\ frames' = Append(frames, updated)
               /\ held' = IF KeepPrefix THEN [empty EXCEPT ![0] = updated[0]] ELSE empty
          ELSE /\ frames' = frames
               /\ held' = updated

Next == \E i, p \in 0..1 : Receive(i, p)
Spec == Init /\ [][Next]_vars
Whole == \A k \in 1..Len(frames) : \A j \in 0..1 : frames[k][j] = k - 1
=========================================================================
