---------------------------- MODULE Boot ----------------------------
EXTENDS Naturals
CONSTANTS CheckEpoch, CheckTicket
Slots == 1..8
\* At boot the server holds a transferable handle in 3 and a revoker in 6.
\* Both name group 2, epoch 1. The client can only receive call-only handles.
Server(s) == CASE s = 3 -> "give" [] s = 6 -> "revoke" [] OTHER -> "empty"
VARIABLES client, epoch, ticket, dest, pending, failure
vars == <<client, epoch, ticket, dest, pending, failure>>
NoReply == [ticket |-> 0, dest |-> 0, seen |-> 0]
Init ==
    /\ client = [i \in Slots |-> IF i = 1 THEN "original" ELSE "empty"]
    /\ epoch = 1 /\ ticket = 0 /\ dest = 0
    /\ pending = NoReply /\ failure = "none"

\* The client calls on slot 1, reserving an empty slot for a reply.
Call(d) ==
    /\ dest = 0 /\ ticket < 3 /\ client[d] = "empty"
    /\ ticket' = ticket + 1 /\ dest' = d
    /\ UNCHANGED <<client, epoch, pending, failure>>

Prepare(s) ==
    /\ dest # 0 /\ pending = NoReply
    /\ Server(s) = "give" /\ epoch = 1
    /\ pending' = [ticket |-> ticket, dest |-> dest, seen |-> epoch]
    /\ UNCHANGED <<client, epoch, ticket, dest, failure>>

\* Future asynchronous design. These can race with a prepared attachment.
Cancel ==
    /\ dest # 0 /\ dest' = 0
    /\ UNCHANGED <<client, epoch, ticket, pending, failure>>
Revoke(s) ==
    /\ Server(s) = "revoke" /\ epoch = 1 /\ epoch' = 2
    /\ UNCHANGED <<client, ticket, dest, pending, failure>>

Deliver ==
    /\ pending # NoReply
    /\ LET current == pending.ticket = ticket /\ pending.dest = dest
           live == pending.seen = epoch
           install == dest # 0 /\ client[pending.dest] = "empty"
                      /\ (~CheckTicket \/ current) /\ (~CheckEpoch \/ live)
       IN /\ client' = IF install THEN [client EXCEPT ![pending.dest] = "copy"] ELSE client
          /\ dest' = IF install THEN 0 ELSE dest
          /\ failure' = CASE install /\ ~current -> "wrong call"
                          [] install /\ ~live -> "revoked during delivery"
                          [] OTHER -> failure
    /\ pending' = NoReply
    /\ UNCHANGED <<ticket, epoch>>

Next == Cancel \/ Deliver \/ (\E s \in Slots : Call(s) \/ Prepare(s) \/ Revoke(s))
Spec == Init /\ [][Next]_vars
IndependentGrant == client[1] = "original"
NoLateInstall == failure = "none"
Bounded == client \in [Slots -> {"original", "copy", "empty"}]
           /\ epoch \in 1..2 /\ ticket \in 0..3 /\ dest \in 0..8
=====================================================================
