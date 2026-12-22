----------------------------- MODULE Pair -----------------------------
EXTENDS Naturals
\* One UDP request crosses a lossy link. A frozen receiver owns the
\* request. The caller can poll twice but sees only its local mailbox.
CONSTANTS AssumeExhausted, RepeatSend, SkipRenew, LoseFrame, AcceptLate
VARIABLES at, reply, caller, sends, polls, funded, stale
vars == <<at,reply,caller,sends,polls,funded,stale>>

Init ==
    /\ at = "wire" /\ reply = "none" /\ caller = "pending"
    /\ sends = 1 /\ polls = 0 /\ funded = FALSE /\ stale = FALSE

Receive ==
    /\ at = "wire" /\ at' \in {"lost","active"}
    /\ UNCHANGED <<reply,caller,sends,polls,funded,stale>>

Expire ==
    /\ at = "active" /\ at' = IF LoseFrame THEN "forgotten" ELSE "frozen"
    /\ UNCHANGED <<reply,caller,sends,polls,funded,stale>>

Renew ==
    /\ at = "frozen" /\ at' = "resumed" /\ funded' = TRUE
    /\ UNCHANGED <<reply,caller,sends,polls,stale>>

Respond ==
    /\ (at = "resumed" \/ (SkipRenew /\ at = "frozen"))
    /\ at' = "sent" /\ reply' = "wire"
    /\ UNCHANGED <<caller,sends,polls,funded,stale>>

Return ==
    /\ reply = "wire" /\ reply' \in {"lost","arrived"}
    /\ UNCHANGED <<at,caller,sends,polls,funded,stale>>

\* A datagram with the old destination port arrives before the new reply.
Late ==
    /\ ~stale /\ caller = "pending" /\ stale' = TRUE
    /\ caller' = IF AcceptLate THEN "done" ELSE caller
    /\ UNCHANGED <<at,reply,sends,polls,funded>>

Check ==
    /\ caller = "pending" /\ reply # "arrived" /\ polls < 2
    /\ polls' = polls+1
    /\ caller' = IF AssumeExhausted THEN "exhausted" ELSE "pending"
    /\ sends' = IF RepeatSend THEN sends+1 ELSE sends
    /\ UNCHANGED <<at,reply,funded,stale>>

Collect ==
    /\ caller = "pending" /\ reply = "arrived" /\ caller' = "done"
    /\ UNCHANGED <<at,reply,sends,polls,funded,stale>>

Next == Receive \/ Expire \/ Renew \/ Respond \/ Return \/ Late \/ Check \/ Collect
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Local == caller \in {"pending","done"}
Single == sends = 1
Paid == reply = "none" \/ funded
Matched == caller = "done" => reply = "arrived"
Progress == <>(at = "lost" \/ reply = "lost" \/ caller = "done")
=======================================================================
