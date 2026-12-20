------------------------------ MODULE Steal ------------------------------
EXTENDS Naturals
\* One saved clerk, three turns, one local dispatcher and two idle peers.
\* Start after the delay. Each CPU can hold one old decision indefinitely
\* while another finishes multiple turns. Time is one unit per winning stop.
CONSTANTS Refresh, Reassign, BillMiss, EarlyRelease, Restart
CPUs == 1..3
Turns == 3
Home(g) == 1 + ((g-1) % 3)
VARIABLES seen, owner, phase, token, queued, source, pc, paid
vars == <<seen,owner,phase,token,queued,source,pc,paid>>
Empty == \A c \in CPUs : seen[c] = 0

Init ==
  /\ seen = [c \in CPUs |-> 0]
  /\ owner = 0 /\ phase = "offered"
  /\ token = 1 /\ queued = 1 /\ source = Home(1)
  /\ pc = 0 /\ paid = 0

Peek(c) ==
  /\ phase = "offered" /\ seen[c] = 0
  /\ seen' = [seen EXCEPT ![c] = token]
  /\ UNCHANGED <<owner,phase,token,queued,source,pc,paid>>

CanTake(c) == phase = "offered" /\ (Refresh \/ seen[c] = token)
Run(c) ==
  /\ seen[c] # 0 /\ CanTake(c)
  /\ owner' = c /\ phase' = "running"
  /\ pc' = IF Restart THEN 0 ELSE pc
  /\ UNCHANGED <<seen,token,queued,source,paid>>

Miss(c) ==
  /\ seen[c] # 0 /\ c # owner /\ ~CanTake(c)
  /\ seen' = [seen EXCEPT ![c] = 0]
  /\ source' = IF Reassign THEN c ELSE source
  /\ paid' = IF BillMiss THEN paid+1 ELSE paid
  /\ UNCHANGED <<owner,phase,token,queued,pc>>

\* Keel has debited the grant and advanced the frame. The next token
\* cannot be selected until its placement has been logged by the winner.
Stop ==
  /\ phase = "running" /\ phase' = "writing"
  /\ token' = token+1 /\ pc' = pc+1 /\ paid' = paid+1
  /\ UNCHANGED <<owner,seen,queued,source>>
Log ==
  /\ phase = "writing"
  /\ seen' = [seen EXCEPT ![owner] = 0]
  /\ phase' = IF token > Turns THEN "done" ELSE "offered"
  /\ owner' = 0 /\ queued' = token /\ source' = Home(token)
  /\ UNCHANGED <<token,pc,paid>>
Release ==
  /\ phase = "done" /\ (EarlyRelease \/ Empty)
  /\ phase' = "released"
  /\ UNCHANGED <<seen,owner,token,queued,source,pc,paid>>

Next == Stop \/ Log \/ Release \/ (\E c \in CPUs : Peek(c) \/ Run(c) \/ Miss(c))
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Original == owner # 0 => seen[owner] = queued
Placement == source = Home(queued)
Once == paid = token-1
Saved == pc = token-1
Pinned == phase = "released" => Empty
Complete == <>(phase = "released")
============================================================================
