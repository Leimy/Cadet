--------------------------- MODULE Coalesce -----------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS NoCAS, SplitCommit, AlwaysRing, LoseWake
Clients == {2,3}
VARIABLES waiting, canceled, proposals, phase, epoch, version, seen,
          bell, sends, acks, stale
vars == <<waiting, canceled, proposals, phase, epoch, version, seen,
          bell, sends, acks, stale>>

\* Compiler running on CPU 1's grant. Both urgent calls are still queued.
Init == /\ waiting = Clients /\ canceled = {} /\ proposals = [i \in Clients |-> {}]
        /\ phase = "running" /\ epoch = 2 /\ version = 6 /\ seen = 0
        /\ bell = "empty" /\ sends = 0 /\ acks = 0 /\ stale = FALSE

\* Two writers may both compute from the same pre-cancellation view.
Read(i) ==
    /\ i \notin canceled /\ proposals[i] = {}
    /\ proposals' = [proposals EXCEPT ![i] = {<<version,waiting>>}]
    /\ UNCHANGED <<waiting,canceled,phase,epoch,version,seen,bell,sends,acks,stale>>

Install(i) ==
    /\ proposals[i] # {}
    /\ proposals' = [proposals EXCEPT ![i] = {}]
    /\ LET old == CHOOSE p \in proposals[i]: TRUE
           ring == phase = "running" /\ (bell = "empty" \/ AlwaysRing)
                   /\ ~(LoseWake /\ epoch > 2)
       IN IF old[1] = version \/ NoCAS
          THEN /\ waiting' = old[2] \ {i} /\ canceled' = canceled \cup {i}
               /\ version' = version + 1
               /\ bell' = IF ring THEN "owed" ELSE bell
               /\ sends' = IF ring THEN sends + 1 ELSE sends
          ELSE UNCHANGED <<waiting,canceled,version,bell,sends>>
    /\ UNCHANGED <<phase,epoch,seen,acks,stale>>

Send == /\ bell = "owed" /\ bell' = "inflight"
        /\ UNCHANGED <<waiting,canceled,proposals,phase,epoch,version,seen,sends,acks,stale>>
Drain == /\ bell = "inflight" /\ bell' = "empty"
         /\ phase' = "choosing" /\ acks' = acks + 1 /\ version' = version + 1
         /\ UNCHANGED <<waiting,canceled,proposals,epoch,seen,sends,stale>>

Snapshot == /\ phase = "choosing" /\ phase' = "deciding" /\ seen' = version
            /\ UNCHANGED <<waiting,canceled,proposals,epoch,version,bell,sends,acks,stale>>
\* A successful early check cannot substitute for checking at commit.
Check == /\ phase = "deciding"
         /\ phase' = IF version = seen THEN "checked" ELSE "choosing"
         /\ UNCHANGED <<waiting,canceled,proposals,epoch,version,seen,bell,sends,acks,stale>>
Commit == /\ phase = "checked"
          /\ IF version = seen \/ SplitCommit
             THEN /\ phase' = IF waiting = {} THEN "medium" ELSE "running"
                  /\ epoch' = epoch + 1 /\ version' = version + 1
                  /\ stale' = (version # seen)
             ELSE /\ phase' = "choosing" /\ UNCHANGED <<epoch,version,stale>>
          /\ UNCHANGED <<waiting,canceled,proposals,seen,bell,sends,acks>>

Next == Send \/ Drain \/ Snapshot \/ Check \/ Commit
        \/ (\E i \in Clients: Read(i) \/ Install(i))
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
NoResurrection == waiting = Clients \ canceled
OneNotice == sends = acks + (IF bell = "empty" THEN 0 ELSE 1)
Fresh == ~stale
Covered == phase = "running" /\ waiting = {} => bell # "empty"
Progress == <>(phase = "medium" /\ canceled = Clients /\ sends = acks)
==========================================================================
