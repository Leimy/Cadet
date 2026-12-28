--------------------------- MODULE Projection ---------------------------
EXTENDS Naturals
CONSTANTS EarlySend, EarlyPublish, LoseChild, RestartRender
\* One initial render, one two-row group. A fresh guest may only
\* read committed rows, even if the crash preceded the first seal.
\* Batches.tla covers the per-row guard and displaced tickets.
Live == 2  \* Before any crash. A reboot records the launch count (0 or 1).
VARIABLES committed, saved, staged, parent, receipt, atCrash, launches
Init == /\ committed = FALSE /\ saved = FALSE /\ staged = FALSE
        /\ parent = 0 /\ receipt = FALSE /\ atCrash = Live /\ launches = 0
Dispatch == /\ IF atCrash = Live THEN launches = 0 ELSE RestartRender
            /\ launches' = launches + 1
            /\ UNCHANGED <<committed,saved,staged,parent,receipt,atCrash>>
Seal == /\ atCrash = Live /\ launches = 1 /\ ~committed
        /\ committed' = TRUE /\ saved' = TRUE
        /\ UNCHANGED <<staged,parent,receipt,atCrash,launches>>
Fragment == /\ saved \/ EarlySend
            /\ staged' = TRUE
            /\ parent' = IF EarlyPublish /\ parent = 0 THEN 1 ELSE parent
            /\ UNCHANGED <<committed,saved,receipt,atCrash,launches>>
Last == /\ staged /\ staged' = FALSE /\ parent' = 2
        /\ UNCHANGED <<committed,saved,receipt,atCrash,launches>>
Ack == /\ parent = 2 /\ receipt' = TRUE
       /\ UNCHANGED <<committed,saved,staged,parent,atCrash,launches>>
Crash == /\ staged' = FALSE /\ receipt' = FALSE /\ atCrash' = launches
         /\ saved' = IF LoseChild THEN FALSE ELSE saved
         /\ UNCHANGED <<committed,parent,launches>>
Next == Dispatch \/ Seal \/ Fragment \/ Last \/ Ack \/ Crash
Durable == committed => saved
Sealed == staged \/ parent # 0 => committed
Whole == parent \in {0,2}
NoRecompute == atCrash # Live => launches = atCrash
======================================================================
