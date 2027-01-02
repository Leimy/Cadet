------------------------------ MODULE Compact -----------------------------
EXTENDS Naturals
\* A mixed two-word view. One held lease snapshots the old manifest.
\* Frame 3 may initially be busy. The issuer serializes mounts and copies.
CONSTANTS EarlyBuy, FlipSource, RewriteLive, ForgetLease, PublishHalf
VARIABLES mem, view, lease, held, rent, busy, phase, written
vars == <<mem,view,lease,held,rent,busy,phase,written>>
Words == {1,2}
Original == [j \in Words |-> j]
Packed == [j \in Words |-> 3]
Read(m,v,j) == m[v[j]][j]
Init == /\ mem = [f \in 1..3 |-> [j \in Words |-> f]]
        /\ view = Original /\ lease = Original /\ held = FALSE
        /\ rent = 0 /\ phase = "serve" /\ busy \in BOOLEAN /\ written = {}
Due == rent = 2 \/ EarlyBuy
Mount ==
    /\ phase = "serve" /\ view = Original
    /\ IF Due /\ (~busy \/ RewriteLive)
       THEN /\ phase' = "copy" /\ UNCHANGED rent
       ELSE /\ rent' = IF rent < 2 THEN rent+1 ELSE 2
            /\ UNCHANGED phase
    /\ UNCHANGED <<mem,view,lease,held,busy,written>>
Acquire ==
    /\ phase = "serve" /\ ~held /\ held' = TRUE /\ lease' = view
    /\ UNCHANGED <<mem,view,rent,busy,phase,written>>
Release ==
    /\ held /\ held' = FALSE
    /\ UNCHANGED <<mem,view,lease,rent,busy,phase,written>>
Unblock ==
    /\ busy /\ busy' = FALSE
    /\ UNCHANGED <<mem,view,lease,held,rent,phase,written>>
Copy(j) ==
    /\ phase = "copy" /\ j \notin written
    /\ mem' = [mem EXCEPT ![3][j] = Read(mem,view,IF FlipSource THEN 3-j ELSE j)]
    /\ written' = written \cup {j}
    /\ UNCHANGED <<view,lease,held,rent,busy,phase>>
Publish ==
    /\ phase = "copy" /\ (written = Words \/ PublishHalf)
    /\ view' = Packed /\ phase' = "serve"
    /\ UNCHANGED <<mem,lease,held,rent,busy,written>>
Recycle(f) ==
    /\ view = Packed /\ (ForgetLease \/ ~held \/ lease = Packed)
    /\ mem' = [mem EXCEPT ![f] = [j \in Words |-> 0]]
    /\ UNCHANGED <<view,lease,held,rent,busy,phase,written>>
Next == Mount \/ Acquire \/ Release \/ Unblock \/ Publish
        \/ (\E j \in Words : Copy(j) \/ Recycle(j)) \/ UNCHANGED vars
Spec == Init /\ [][Next]_vars
Priced == phase = "copy" => rent = 2
Spare == phase = "copy" => ~busy
Stable == \A j \in Words : Read(mem,view,j) = j
Pinned == held => \A j \in Words : Read(mem,lease,j) = j
=============================================================================
