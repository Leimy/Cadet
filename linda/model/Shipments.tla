----------------------------- MODULE Shipments -----------------------------
EXTENDS Naturals
CONSTANTS SplitCommit, ForgetDispatch, TrustSender, ReplayShipment, NewTracking
Clients == {1, 2}
\* One (Space, ticket) key. Both clients may retry indefinitely. Request
\* 1 is the exact finished tuple. Request 2 changes the destination.
VARIABLES packed, manifest, count, pending, ack, wrong
Init == /\ packed = FALSE /\ manifest = 0 /\ count = 0 /\ wrong = FALSE
        /\ pending = [i \in Clients |-> 0] /\ ack = pending

Finish == /\ ~packed /\ packed' = TRUE
          /\ UNCHANGED <<manifest, count, pending, ack, wrong>>

Dispatch(i, request) ==
    /\ packed /\ pending[i] = 0 /\ (request = 1 \/ TrustSender)
    /\ IF manifest = 0
          THEN /\ count' = count + 1
               /\ manifest' = IF SplitCommit THEN 0 ELSE count'
               /\ pending' = [pending EXCEPT ![i] = manifest']
          ELSE /\ count' = IF ReplayShipment THEN count + 1 ELSE count
               /\ UNCHANGED manifest
               /\ pending' = [pending EXCEPT ![i] = IF NewTracking THEN manifest+1 ELSE manifest]
    /\ wrong' = (wrong \/ request # 1)
    /\ UNCHANGED <<packed, ack>>

Deliver(i) ==
    /\ pending[i] # 0
    /\ ack' = [ack EXCEPT ![i] = pending[i]]
    /\ pending' = [pending EXCEPT ![i] = 0]
    /\ UNCHANGED <<packed, manifest, count, wrong>>

\* The Station may die at the commit boundary before sending any reply.
Crash == /\ pending' = [i \in Clients |-> 0]
         /\ manifest' = IF ForgetDispatch THEN 0 ELSE manifest
         /\ UNCHANGED <<packed, count, wrong, ack>>
Next == Finish \/ Crash \/ \E i \in Clients :
          Deliver(i) \/ \E r \in {1, 2} : Dispatch(i,r)

ShipOnce == count <= 1
AsPacked == ~wrong /\ (count > 0 => packed)
SameTracking == \A i \in Clients : ack[i] = 0 \/ ack[i] = 1
=============================================================================
