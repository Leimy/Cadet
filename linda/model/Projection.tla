--------------------------- MODULE Projection ---------------------------
EXTENDS Naturals
CONSTANTS EarlySend, EarlyPublish, LoseChild
\* A two-row merge can be retried in full after either side restarts.
\* Batches.tla covers the per-row guard and displaced tickets.
VARIABLES committed, saved, staged, parent, receipt
Init == /\ committed = FALSE /\ saved = FALSE /\ staged = FALSE
        /\ parent = 0 /\ receipt = FALSE
Seal == /\ ~committed /\ committed' = TRUE /\ saved' = TRUE
        /\ UNCHANGED <<staged,parent,receipt>>
Fragment == /\ saved \/ EarlySend
            /\ staged' = TRUE
            /\ parent' = IF EarlyPublish /\ parent = 0 THEN 1 ELSE parent
            /\ UNCHANGED <<committed,saved,receipt>>
Last == /\ staged /\ staged' = FALSE /\ parent' = 2
        /\ UNCHANGED <<committed,saved,receipt>>
Ack == /\ parent = 2 /\ receipt' = TRUE
       /\ UNCHANGED <<committed,saved,staged,parent>>
Crash == /\ staged' = FALSE /\ receipt' = FALSE
         /\ saved' = IF LoseChild THEN FALSE ELSE saved
         /\ UNCHANGED <<committed,parent>>
Next == Seal \/ Fragment \/ Last \/ Ack \/ Crash
Durable == committed => saved
Sealed == staged \/ parent # 0 => committed
Whole == parent \in {0,2}
======================================================================
