---------------------------- MODULE WebDisk ----------------------------
EXTENDS Naturals
\* The selector names the last flushed journal slot. A draft advances
\* the journal sequence without changing the published revision.
CONSTANTS EarlyExpose, RestoreDraft, AckEarly, GateOnReply
VARIABLES epoch, head, draft, visible, acknowledged, phase, editing
vars == <<epoch, head, draft, visible, acknowledged, phase, editing>>
Init == /\ epoch = 1 /\ head = 1 /\ draft = 0
        /\ visible = 1 /\ acknowledged = 1 /\ phase = "ready" /\ editing = FALSE
Stage ==
    /\ phase = "ready" /\ epoch < 5
    /\ editing' \in BOOLEAN
    /\ phase' = "staged"
    /\ visible' = IF EarlyExpose /\ ~editing' THEN epoch+1 ELSE visible
    /\ acknowledged' = IF AckEarly /\ ~editing' THEN epoch+1 ELSE acknowledged
    /\ UNCHANGED <<epoch, head, draft>>
Commit ==
    /\ phase = "staged" /\ phase' = "committed"
    /\ epoch' = epoch+1
    /\ head' = IF editing THEN head ELSE epoch'
    /\ draft' = IF editing THEN epoch' ELSE draft
    /\ UNCHANGED <<visible, acknowledged, editing>>
Expose ==
    /\ phase = "committed" /\ phase' = "ready"
    /\ visible' = head /\ acknowledged' = head
    /\ UNCHANGED <<epoch, head, draft, editing>>
\* A turn can end with a committed parent and no prompt. HTTP must
\* still receive that parent. No subsequent edit until restart.
Exhaust ==
    /\ phase = "committed" /\ phase' = "stopped"
    /\ visible' = IF GateOnReply THEN visible ELSE head
    /\ UNCHANGED <<epoch, head, draft, acknowledged, editing>>
Crash ==
    /\ phase' = "down" /\ visible' = 0
    /\ UNCHANGED <<epoch, head, draft, acknowledged, editing>>
Recover ==
    /\ phase = "down" /\ phase' = "ready"
    /\ visible' = IF RestoreDraft /\ draft > head THEN draft ELSE head
    /\ UNCHANGED <<epoch, head, draft, acknowledged, editing>>
Next == Stage \/ Commit \/ Expose \/ Exhaust \/ Crash \/ Recover
Spec == Init /\ [][Next]_vars
Durable == visible <= head /\ acknowledged <= head
Latest == phase \in {"ready","stopped"} => visible = head
========================================================================
