--------------------------- MODULE Relief ----------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS BlindStore, ChargeLoser, IgnoreRevoke, NeedAck
Actors == {2,3}
Fund(i) == IF i = 2 THEN 2 ELSE 4
VARIABLES live, seen, epoch, winner, wins, balance, grant, phase, ack, spent
vars == <<live,seen,epoch,winner,wins,balance,grant,phase,ack,spent>>

Init == /\ live = Actors /\ seen = {} /\ epoch = 2 /\ winner = 0
        /\ wins = 0 /\ balance = [i \in Actors |-> Fund(i)] /\ grant = 0
        /\ phase = "open" /\ ack = FALSE /\ spent = 0
Observe(i) ==
    /\ phase = "open" /\ i \in live \ seen
    /\ seen' = seen \cup {i}
    /\ UNCHANGED <<live,epoch,winner,wins,balance,grant,phase,ack,spent>>

\* Stronger than the guest's pre-publication withdrawal. Model revocation
\* after observation too. The rights bits participate in the same CAS.
Revoke ==
    /\ phase = "open" /\ 2 \in live /\ live' = {3}
    /\ UNCHANGED <<seen,epoch,winner,wins,balance,grant,phase,ack,spent>>

Offer(i) ==
    /\ i \in seen /\ (epoch = 2 \/ BlindStore)
    /\ (i \in live \/ IgnoreRevoke)
    /\ seen' = seen \ {i}
    /\ epoch' = epoch + 1 /\ winner' = i /\ wins' = wins + 1
    /\ balance' = [j \in Actors |-> IF j = i \/ ChargeLoser THEN 0 ELSE balance[j]]
    /\ grant' = Fund(i) /\ phase' = "installed"
    /\ UNCHANGED <<live,ack,spent>>

\* The installing actor can stop forever after its conditional store.
Confirm == /\ phase = "installed" /\ ~ack /\ ack' = TRUE
           /\ UNCHANGED <<live,seen,epoch,winner,wins,balance,grant,phase,spent>>
Run == /\ phase = "installed" /\ (ack \/ ~NeedAck)
       /\ phase' = "running"
       /\ UNCHANGED <<live,seen,epoch,winner,wins,balance,grant,ack,spent>>
Settle ==
    /\ phase = "running" /\ phase' = "done"
    /\ spent' \in 1..grant /\ grant' = 0
    /\ balance' = [balance EXCEPT ![winner] = grant - spent']
    /\ UNCHANGED <<live,seen,epoch,winner,wins,ack>>

Next == Revoke \/ Confirm \/ Run \/ Settle \/ (\E i \in Actors: Observe(i) \/ Offer(i))
Spec == Init /\ [][Next]_vars /\ WF_vars(Run) /\ WF_vars(Settle)
OneWinner == wins <= 1
Authorized == winner = 0 \/ winner \in live
Conserved == balance[2] + balance[3] + grant + spent = 6
LoserIntact == \A i \in Actors \ {winner} : balance[i] = Fund(i)
Independent == (phase = "installed") ~> (phase = "done")
======================================================================
