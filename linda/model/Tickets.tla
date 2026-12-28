----------------------------- MODULE Tickets -----------------------------
EXTENDS Naturals
CONSTANTS OldRevision, OldTransfer, WrongWorker, Reopen, DuplicateWrite, LooseReceipt
Workers == {1, 2}
Results == {4, 9}

\* One durable ticket. A revision names an attempt, including after a
\* transfer back to the original worker. Issued requests can arrive late.
VARIABLES phase, rev, owner, issued, receipt, ack, published, stale
stable == <<phase, rev, owner, issued, receipt, published, stale>>
Init == /\ phase = "ready" /\ rev = 1 /\ owner = 0 /\ issued = {}
        /\ receipt = <<>> /\ ack = <<>> /\ published = 0 /\ stale = FALSE

Assign(w, seen) ==
    /\ phase = "ready" \/ phase = "held" \/ (Reopen /\ phase = "done")
    /\ w # owner /\ rev < 5
    /\ (seen = rev \/ (OldTransfer /\ <<seen, owner>> \in issued))
    /\ stale' = (seen # rev)
    /\ phase' = "held" /\ owner' = w /\ rev' = rev + 1
    /\ issued' = issued \cup {<<rev', w>>}
    /\ ack' = <<>> /\ UNCHANGED <<receipt, published>>

\* A worker can also send somebody else's observed revision. Neither
\* matching just the revision nor matching just the name is sufficient.
Finish(r, w, value) ==
    /\ phase = "held" /\ (r = rev \/ OldRevision)
    /\ w = owner \/ WrongWorker
    /\ stale' = (r # rev \/ w # owner)
    /\ phase' = "done" /\ rev' = rev + 1
    /\ receipt' = <<r, w, value>> /\ ack' = receipt'
    /\ published' = published + 1 /\ UNCHANGED <<owner, issued>>

Retry(value) ==
    /\ phase = "done" /\ (receipt[3] = value \/ LooseReceipt)
    /\ ack' = <<receipt[1], receipt[2], value>>
    /\ published' = IF DuplicateWrite THEN published + 1 ELSE published
    /\ UNCHANGED <<phase, rev, owner, issued, receipt, stale>>
CrashOrLoss == /\ ack' = <<>> /\ UNCHANGED stable
Next == \/ \E w \in Workers, r \in 1..rev : Assign(w, r)
        \/ \E a \in issued, w \in Workers, v \in Results : Finish(a[1], w, v)
        \/ \E v \in Results : Retry(v)
        \/ CrashOrLoss

Current == ~stale
Terminal == published > 0 => phase = "done"
Once == published <= 1
Exact == ack = <<>> \/ ack = receipt
=============================================================================
