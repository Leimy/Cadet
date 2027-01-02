---------------------------- MODULE WebMerge ----------------------------
EXTENDS Naturals
\* A request imports cover -> title -> heading. Equal values stand for
\* identical source. The parent starts at the fork base, with no cover.
CONSTANTS DirectOnly, SkipDraft, SkipParent
VARIABLES parent, draft, chosen, candidate, phase, pRev, dRev
vars == <<parent, draft, chosen, candidate, phase, pRev, dRev>>
Init ==
    /\ parent = [cover |-> 0, title |-> 1, heading |-> 1]
    /\ draft \in [cover : {1}, title : 1..2, heading : 1..2]
    /\ chosen \in SUBSET {"title", "heading"}
    /\ candidate = parent /\ phase = "ready"
    /\ pRev = 1 /\ dRev = 1
Check ==
    /\ phase = "ready"
    /\ candidate' = [k \in DOMAIN parent |->
            IF k = "cover" \/ k \in chosen THEN draft[k] ELSE parent[k]]
    /\ phase' = IF candidate'.title = draft.title /\
                   (DirectOnly \/ candidate'.heading = draft.heading)
                THEN "checked" ELSE "rejected"
    /\ UNCHANGED <<parent, draft, chosen, pRev, dRev>>
EditDraft ==
    /\ phase = "checked" /\ dRev = 1
    /\ draft' = [draft EXCEPT !.heading = 3] /\ dRev' = 2
    /\ UNCHANGED <<parent, chosen, candidate, phase, pRev>>
EditParent ==
    /\ phase = "checked" /\ pRev = 1
    /\ parent' = [parent EXCEPT !.heading = 3] /\ pRev' = 2
    /\ UNCHANGED <<draft, chosen, candidate, phase, dRev>>
Submit ==
    /\ phase = "checked"
    /\ phase' = IF (dRev = 1 \/ SkipDraft) /\ (pRev = 1 \/ SkipParent)
                THEN "accepted" ELSE "rejected"
    /\ parent' = IF phase' = "accepted" THEN candidate ELSE parent
    /\ UNCHANGED <<draft, chosen, candidate, pRev, dRev>>
Next == Check \/ EditDraft \/ EditParent \/ Submit
        \/ (phase \in {"accepted", "rejected"} /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars
Fresh == phase = "accepted" => parent = draft /\ pRev = 1 /\ dRev = 1
Atomic == phase = "rejected" => parent.cover = 0 /\ parent.title = 1
                               /\ parent.heading = (IF pRev = 1 THEN 1 ELSE 3)
=========================================================================
