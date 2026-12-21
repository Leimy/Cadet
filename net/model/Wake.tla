---------------------------- MODULE Wake ----------------------------
EXTENDS Naturals
\* One parked turn moving to a new queue. Two posts may coalesce.
\* No timer. An unrelated, delayed SGI may already be pending.
CONSTANTS SkipRoute, IgnoreRescan, SkipIPI, RunOnIRQ
VARIABLES posts, routed, flag, irq, sent, pc
vars == <<posts,routed,flag,irq,sent,pc>>

Init ==
    /\ posts = 0 /\ routed = FALSE /\ flag = "active"
    /\ irq \in BOOLEAN /\ sent = 0 /\ pc = "scan"

\* The second of route and first post observes the first and kicks.
Kick ==
    /\ flag' = "rescan"
    /\ IF flag = "waiting" /\ ~SkipIPI
          THEN /\ irq' = TRUE /\ sent' = sent + 1
          ELSE UNCHANGED <<irq,sent>>

Place ==
    /\ ~routed /\ routed' = TRUE
    /\ IF posts > 0 /\ ~SkipRoute THEN Kick ELSE UNCHANGED <<flag,irq,sent>>
    /\ UNCHANGED <<posts,pc>>

Post ==
    /\ posts < 2 /\ posts' = posts + 1
    /\ IF routed /\ posts = 0 THEN Kick ELSE UNCHANGED <<flag,irq,sent>>
    /\ UNCHANGED <<routed,pc>>

Ready == routed /\ posts > 0
Scan ==
    /\ pc = "scan"
    /\ pc' = IF Ready THEN "run" ELSE "gap"
    /\ UNCHANGED <<posts,routed,flag,irq,sent>>

Arm ==
    /\ pc = "gap"
    /\ IF flag = "rescan" /\ ~IgnoreRescan
          THEN /\ pc' = "scan" /\ flag' = "active"
          ELSE /\ pc' = "armed" /\ flag' = "waiting"
    /\ UNCHANGED <<posts,routed,irq,sent>>

Sleep ==
    /\ pc = "armed" /\ pc' = "wfi"
    /\ UNCHANGED <<posts,routed,flag,irq,sent>>

Receive ==
    /\ pc = "wfi" /\ irq /\ irq' = FALSE /\ flag' = "active"
    /\ pc' = IF RunOnIRQ THEN "run" ELSE "scan"
    /\ UNCHANGED <<posts,routed,sent>>

Next == Place \/ Post \/ Scan \/ Arm \/ Sleep \/ Receive
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Authorized == pc = "run" => Ready
Coalesced == sent <= 1
Progress == <>(pc = "run")
=====================================================================
