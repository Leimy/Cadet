--------------------------- MODULE Session ---------------------------
EXTENDS Naturals, Sequences
\* One admitted clerk (ID 8) shares a guest with one packet and a serial
\* sample. The network marker and the complement of ID 8 have the same
\* numeric value. A leading zero distinguishes control from completion.
CONSTANTS Untagged, FreezeIdle, ReuseRoot, DropOnEOF
VARIABLES job, net, sample, stream, detached, closed, root, debit, received
vars == <<job,net,sample,stream,detached,closed,root,debit,received>>

Init ==
    /\ job = "admitted" /\ net = "quiet" /\ sample = "none"
    /\ stream = <<>> /\ detached = FALSE /\ closed = FALSE
    /\ root = "clerk" /\ debit = 0 /\ received = 0

Load ==
    /\ job = "admitted" /\ job' = "running"
    /\ root' = IF ReuseRoot THEN "device" ELSE "clerk"
    /\ UNCHANGED <<net,sample,stream,detached,closed,debit,received>>

Finish ==
    /\ job = "running" /\ job' = "complete"
    /\ stream' = Append(stream, <<8>>)
    /\ UNCHANGED <<net,sample,detached,closed,root,debit,received>>

Send ==
    /\ net = "quiet" /\ net' = "pending"
    /\ UNCHANGED <<job,sample,stream,detached,closed,root,debit,received>>

Echo ==
    /\ net = "pending" /\ ~(FreezeIdle /\ job = "settled")
    /\ net' = "replied"
    /\ UNCHANGED <<job,sample,stream,detached,closed,root,debit,received>>

Observe ==
    /\ net = "replied" /\ sample = "none" /\ sample' = "posted"
    /\ stream' = Append(stream, IF Untagged THEN <<8>> ELSE <<0,8>>)
    /\ UNCHANGED <<job,net,detached,closed,root,debit,received>>

Decode ==
    /\ Len(stream) > 0 /\ stream' = Tail(stream)
    /\ IF Head(stream) = <<8>>
          THEN /\ debit' = debit+1 /\ job' = "settled"
               /\ UNCHANGED <<sample,received>>
          ELSE /\ received' = received+1 /\ sample' = "read"
               /\ UNCHANGED <<job,debit>>
    /\ UNCHANGED <<net,detached,closed,root>>

Detach ==
    /\ sample = "read" /\ ~detached /\ detached' = TRUE
    /\ UNCHANGED <<job,net,sample,stream,closed,root,debit,received>>

Stop ==
    /\ detached /\ (DropOnEOF \/ job = "settled") /\ closed' = TRUE
    /\ UNCHANGED <<job,net,sample,stream,detached,root,debit,received>>

Next == ~closed /\ (Load \/ Finish \/ Send \/ Echo \/ Observe \/ Decode \/ Detach \/ Stop)
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Separate == root = "clerk"
Reconciled == debit <= 1 /\ received <= 1 /\ (closed => debit = 1 /\ Len(stream) = 0)
Progress == <>(closed /\ received = 1 /\ debit = 1)
======================================================================
