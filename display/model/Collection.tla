--------------------------- MODULE Collection ---------------------------
EXTENDS Naturals
CONSTANTS Early, Overwrite, AcceptOld
VARIABLES object, published, rev, seen, bad
vars == <<object,published,rev,seen,bad>>

\* One immutable object, one journal. Staging lives only in RAM. A second
\* console can present an old observation after a checkpoint or reboot.
Init == /\ object = "absent" /\ published = FALSE
        /\ rev = 1 /\ seen = 1 /\ bad = FALSE
Stage == /\ object = "absent" /\ object' = "partial"
         /\ UNCHANGED <<published,rev,seen,bad>>
Seal == /\ object = "partial" /\ object' = "sealed"
        /\ UNCHANGED <<published,rev,seen,bad>>
Replace == /\ Overwrite /\ object = "sealed" /\ object' = "other"
           /\ UNCHANGED <<published,rev,seen,bad>>
Observe == /\ seen' = rev /\ UNCHANGED <<object,published,rev,bad>>
Write(link) ==
    /\ rev < 4 /\ (AcceptOld \/ seen = rev)
    /\ ~link \/ object = "sealed" \/ (Early /\ object = "partial")
    /\ published' = (published \/ link)
    /\ rev' = rev + 1 /\ bad' = (seen # rev)
    /\ UNCHANGED <<object,seen>>
Crash == /\ object' = IF object = "partial" THEN "absent" ELSE object
         /\ UNCHANGED <<published,rev,seen,bad>>
Next == Stage \/ Seal \/ Observe \/ Replace \/ Write(TRUE) \/ Write(FALSE) \/ Crash
Durable == published => object = "sealed"
Fresh == ~bad
=========================================================================
