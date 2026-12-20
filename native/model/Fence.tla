----------------------------- MODULE Fence -----------------------------
EXTENDS Naturals
\* One committed slice. A CPU can disappear while executing either of
\* the next two turns. The running CPU can also win the race to stop.
CONSTANTS StaleReply, DirtyCopy, BillLost, FreshGrant, Recycle
VARIABLES cap, phase, owner, old, version, pc, image, paid, credit, result
vars == <<cap,phase,owner,old,version,pc,image,paid,credit,result>>

Init ==
  /\ cap \in {2,3,4} /\ phase = "ready" /\ owner = 1 /\ old = 0
  /\ version = 2 /\ pc = 1 /\ image = 1
  /\ paid = 1 /\ credit = cap-1 /\ result = 0

\* Private speculative writes precede the stop, even when the CPU fails.
Run ==
  /\ phase = "ready"
  /\ phase' = "running" /\ image' = pc+1
  /\ UNCHANGED <<cap,owner,old,version,pc,paid,credit,result>>

\* Fence and Stop represent the competing atomic claims. The saved PC,
\* read set and memory are represented by the same committed step number.
Revoke ==
  /\ owner = 1 /\ phase = "running"
  /\ phase' = "ready" /\ owner' = 2 /\ old' = version
  /\ version' = version+1 /\ image' = IF DirtyCopy THEN image ELSE pc
  /\ paid' = IF BillLost THEN paid+1 ELSE paid
  /\ credit' = IF FreshGrant THEN cap ELSE credit
  /\ UNCHANGED <<cap,pc,result>>

Stop ==
  /\ phase = "running"
  /\ credit' = credit-1 /\ paid' = paid+1 /\ pc' = pc+1
  /\ version' = version+1
  /\ phase' = IF pc=2 \/ credit=1 THEN "done" ELSE "ready"
  /\ result' = IF pc=2 /\ credit>1 THEN image ELSE 0
  /\ UNCHANGED <<cap,owner,old,image>>

\* The other CPU can come back before or after settlement, or stay
\* offline forever. It has no authority to submit a late value.
Return ==
  /\ old # 0 /\ old < version
  /\ old' = 0 /\ result' = IF StaleReply THEN 999 ELSE result
  /\ UNCHANGED <<cap,phase,owner,version,pc,image,paid,credit>>

Free ==
  /\ phase = "done" /\ (old=0 \/ Recycle)
  /\ phase' = "free"
  /\ UNCHANGED <<cap,owner,old,version,pc,image,paid,credit,result>>

Advance == Run \/ Stop \/ Revoke
Next == Advance \/ Return \/ Free
Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)
Once == paid = pc
Conserved == credit + paid = cap
Snapshot == image = (IF phase="running" THEN pc+1 ELSE pc)
NoZombie == result = (IF pc=3 /\ credit>0 THEN 3 ELSE 0)
Isolated == phase="free" => old=0
Settles == <>(phase \in {"done","free"})
========================================================================
