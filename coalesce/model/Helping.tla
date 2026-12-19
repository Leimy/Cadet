---------------------------- MODULE Helping ----------------------------
EXTENDS Naturals
CONSTANTS Exclusive, DoubleDrain, StopOnEmpty, RequireSingle
Senders == {2,3}
VARIABLES epoch, pending, checked, writes, irq, drains, timer, published
vars == <<epoch, pending, checked, writes, irq, drains, timer, published>>

\* CPU 2 has published the withdrawal. It may stop forever at any point.
\* CPU 3 may help independently of withdrawing its own request.
Init == /\ epoch = 2 /\ pending = 2 /\ timer = TRUE /\ published = 1
        /\ checked = [i \in Senders |-> 0]
        /\ writes = 0 /\ irq = 0 /\ drains = 0

\* 0 means ready to check, 1 means finished, larger values hold epochs.
Check(i) ==
    /\ checked[i] = 0 /\ pending = epoch
    /\ i = 3 \/ epoch = 2
    /\ ~(Exclusive /\ i = 3 /\ checked[2] = epoch)
    /\ checked' = [checked EXCEPT ![i] = pending]
    /\ UNCHANGED <<epoch,pending,writes,irq,drains,timer,published>>

\* No atomic transaction spans the load and ICC_SGI1R_EL1.
\* Two writes can produce one or two interrupts. SGIs carry no epoch.
Send(i) ==
    /\ checked[i] >= 2
    /\ checked' = [checked EXCEPT ![i] = 1]
    /\ writes' = writes + 1
    /\ irq' \in {1, irq + 1}
    /\ UNCHANGED <<epoch,pending,drains,timer,published>>

\* Linearize the receiver at its successful drain or empty observation.
Deliver ==
    /\ irq > 0 /\ irq' = irq - 1
    /\ drains' = IF pending # 0 \/ DoubleDrain THEN drains + 1 ELSE drains
    /\ timer' = IF pending = epoch \/ StopOnEmpty THEN FALSE ELSE timer
    /\ pending' = 0
    /\ UNCHANGED <<epoch,checked,writes,published>>

Resume ==
    /\ epoch = 2 /\ pending = 0
    /\ epoch' = 3 /\ timer' = TRUE
    /\ UNCHANGED <<pending,checked,writes,irq,drains,published>>

\* Optional independent withdrawal. An old SGI may now serve it.
PublishAgain ==
    /\ epoch = 3 /\ published = 1 /\ checked[3] < 2
    /\ published' = 2 /\ pending' = 3
    /\ checked' = [checked EXCEPT ![3] = 0]
    /\ UNCHANGED <<epoch,writes,irq,drains,timer>>

Help == Check(3) \/ Send(3)
Next == Check(2) \/ Send(2) \/ Help \/ Deliver \/ Resume \/ PublishAgain
Spec == Init /\ [][Next]_vars /\ WF_vars(Help) /\ WF_vars(Deliver)
Once == drains + (IF pending = 0 THEN 0 ELSE 1) = published
LiveTimer == timer = (drains = epoch - 2)
OneWrite == RequireSingle => writes <= published
Progress == (pending # 0) ~> (pending = 0)
========================================================================
