------------------------------ MODULE Sleep ------------------------------
EXTENDS Naturals
\* One latch for two producers. Input 1 is unbound, 2 is bound. The
\* driver can be between its final empty check and its wait when an IRQ
\* arrives. A software post can coalesce with an interrupt in any order.
CONSTANTS LoseEdge, SkipRearm, BillIdle, BillEarly
VARIABLES sent, used, irq, masked, bell, pc, post, idle, link, app
vars == <<sent,used,irq,masked,bell,pc,post,idle,link,app>>

Init ==
    /\ sent = 0 /\ used = 0 /\ irq = FALSE /\ masked = FALSE
    /\ bell = "empty" /\ pc = "check" /\ post = FALSE
    /\ idle = 0 /\ link = 0 /\ app = 0

Input ==
    /\ sent < 2 /\ sent' = sent+1 /\ irq' = TRUE
    /\ UNCHANGED <<used,masked,bell,pc,post,idle,link,app>>

Notify ==
    /\ bell' = IF LoseEdge /\ bell # "asleep" THEN bell ELSE "posted"
    /\ pc' = IF pc = "parked" THEN "check" ELSE pc
Interrupt ==
    /\ irq /\ ~masked /\ masked' = TRUE /\ Notify
    /\ UNCHANGED <<sent,used,irq,post,idle,link,app>>
Signal ==
    /\ ~post /\ post' = TRUE /\ Notify
    /\ UNCHANGED <<sent,used,irq,masked,idle,link,app>>

\* Read-to-clear and rearm before draining. One IRQ may cover both inputs.
Drain ==
    /\ pc = "check" /\ irq' = FALSE /\ masked' = (masked /\ SkipRearm)
    /\ IF used < sent
          THEN /\ used' = used+1 /\ link' = link+1
               /\ app' = IF used = 1 \/ BillEarly THEN app+1 ELSE app
               /\ pc' = "check"
          ELSE /\ pc' = "wait" /\ UNCHANGED <<used,link,app>>
    /\ UNCHANGED <<sent,bell,post,idle>>

Wait ==
    /\ pc = "wait"
    /\ IF bell = "posted"
          THEN /\ bell' = "empty" /\ pc' = "check"
          ELSE /\ bell' = "asleep" /\ pc' = "parked"
    /\ UNCHANGED <<sent,used,irq,masked,post,idle,link,app>>

Quiet ==
    /\ pc = "parked" /\ idle < 2 /\ idle' = idle+1
    /\ link' = IF BillIdle THEN link+1 ELSE link
    /\ UNCHANGED <<sent,used,irq,masked,bell,pc,post,app>>

Next == Input \/ Interrupt \/ Signal \/ Drain \/ Wait \/ Quiet
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Pay == link = used /\ app = (IF used = 2 THEN 1 ELSE 0)
Park == (pc = "parked") = (bell = "asleep")
Done == <>(used = 2 /\ pc = "parked" /\ post)
=============================================================================
