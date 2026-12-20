--------------------------- MODULE Channel ---------------------------
EXTENDS Naturals
\* A bounded request/reply link. Sequence 2 is dropped and still needs
\* a reply. Each producer publishes into a different read-only peer page.
CONSTANTS Oversubscribe, IgnoreStamp, EarlyStamp, SilentDrop
N == 6
Slot(i) == (i-1) % 2
VARIABLES sent, served, ack, data, stamp, reply, stale
vars == <<sent,served,ack,data,stamp,reply,stale>>
Blank == [i \in 0..1 |-> 0]
Init ==
  /\ sent = 0 /\ served = 0 /\ ack = 0
  /\ data = Blank /\ stamp = Blank /\ reply = Blank /\ stale = FALSE

Send ==
  LET n == sent+1 IN
  /\ sent < N /\ (Oversubscribe \/ n <= ack+2)
  /\ sent' = n
  /\ data' = IF EarlyStamp THEN data ELSE [data EXCEPT ![Slot(n)] = n]
  /\ stamp' = [stamp EXCEPT ![Slot(n)] = n]
  /\ UNCHANGED <<served,ack,reply,stale>>

Serve ==
  LET n == served+1 IN
  /\ served < N
  /\ stamp[Slot(n)] = n \/ (IgnoreStamp /\ stamp[Slot(n)] > 0)
  /\ stale' = (stale \/ data[Slot(n)] # n)
  /\ served' = n
  /\ reply' = IF SilentDrop /\ n=2 THEN reply ELSE [reply EXCEPT ![Slot(n)] = n]
  /\ UNCHANGED <<sent,ack,stamp,data>>

Collect ==
  /\ ack < N /\ reply[Slot(ack+1)] = ack+1
  /\ ack' = ack+1
  /\ UNCHANGED <<sent,served,data,stamp,reply,stale>>

Next == Send \/ Serve \/ Collect
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Fresh == ~stale
Credits == ack <= served /\ served <= sent /\ sent <= ack+2
Drained == <>(ack=N)
======================================================================
