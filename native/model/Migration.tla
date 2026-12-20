-------------------------- MODULE Migration --------------------------
EXTENDS Naturals, FiniteSets
\* One immutable ticket per clerk, distinct sponsors. A CPU may keep a
\* stale offer while its peer runs the clerk and republishes the frame.
CONSTANTS DoubleRun, StaleResume, WrongSponsor, ResetGrant, BillQueue
Cores == 1..2
Jobs == 1..3
Cap(j) == IF j = 2 THEN 3 ELSE 2
Other(j) == IF j = 3 THEN 1 ELSE j + 1

VARIABLES seen, running, version, credit, charged
vars == <<seen, running, version, credit, charged>>
Free(j) == \A c \in Cores : running[c] # j

Init ==
  /\ seen = [c \in Cores |-> <<0,0>>]
  /\ running = [c \in Cores |-> 0]
  /\ version = [j \in Jobs |-> 1]
  /\ credit = [j \in Jobs |-> Cap(j)]
  /\ charged = [j \in Jobs |-> 0]

Peek(c,j) ==
  /\ running[c] = 0 /\ Free(j) /\ credit[j] > 0
  /\ seen' = [seen EXCEPT ![c] = <<j,version[j]>>]
  /\ UNCHANGED <<running,version,credit,charged>>

Claim(c,j) ==
  /\ running[c] = 0 /\ credit[j] > 0
  /\ seen[c][1] = j
  /\ StaleResume \/ seen[c][2] = version[j]
  /\ DoubleRun \/ Free(j)
  /\ running' = [running EXCEPT ![c] = j]
  /\ credit' = IF ResetGrant THEN [credit EXCEPT ![j] = Cap(j)] ELSE credit
  /\ UNCHANGED <<seen,version,charged>>

\* elapsed can exceed remaining credit. The stop, debit and new offer
\* are one visible handoff, including when another CPU resumes next.
Stop(c,j,elapsed) ==
  LET used == IF elapsed > credit[j] THEN credit[j] ELSE elapsed
      payer == IF WrongSponsor THEN Other(j) ELSE j
  IN /\ running[c] = j
     /\ running' = [running EXCEPT ![c] = 0]
     /\ credit' = [credit EXCEPT ![j] = @ - used]
     /\ charged' = [charged EXCEPT ![payer] = @ + used + (IF BillQueue THEN 1 ELSE 0)]
     /\ version' = [version EXCEPT ![j] = @ + 1]
     /\ UNCHANGED seen

Next == \E c \in Cores, j \in Jobs :
          Peek(c,j) \/ Claim(c,j) \/ (\E dt \in 1..3 : Stop(c,j,dt))
Spec == Init /\ [][Next]_vars
Exclusive == \A j \in Jobs : Cardinality({c \in Cores : running[c] = j}) <= 1
Fresh == \A c \in Cores : running[c] # 0 => seen[c] = <<running[c],version[running[c]]>>
Conserved == \A j \in Jobs : charged[j] + credit[j] = Cap(j)
Bounded == \A j \in Jobs : credit[j] \in 0..Cap(j) /\ charged[j] \in 0..Cap(j)
======================================================================
