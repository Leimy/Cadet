---------------------------- MODULE Allowance ----------------------------
EXTENDS Naturals
\* Three arrivals compete for one dispatch per period. Control can use
\* two independent reserve units. Collapse the lock and wakeup delivery
\* to atomic steps. A parked dispatcher requires a refill or an alarm.
CONSTANTS TickIdle, SpendReserve, SecondRefill, BankPeriods, NoAlarm
VARIABLES left, reserve, controls, fuel, arrived, done, parked, alarm, skipped
vars == <<left,reserve,controls,fuel,arrived,done,parked,alarm,skipped>>
Init ==
    /\ left = 1 /\ reserve = 2 /\ controls = 0 /\ fuel = 0
    /\ arrived = 0 /\ done = 0 /\ parked = FALSE /\ alarm = FALSE /\ skipped = 0
Arrive ==
    /\ arrived < 3 /\ arrived' = arrived + 1
    /\ UNCHANGED <<left,reserve,controls,fuel,done,parked,alarm,skipped>>
Dispatch ==
    /\ arrived > done /\ ~parked /\ left > 0
    /\ done' = done + 1 /\ left' = left - 1
    /\ reserve' = IF SpendReserve /\ reserve > 0 THEN reserve - 1 ELSE reserve
    /\ UNCHANGED <<controls,fuel,arrived,parked,alarm,skipped>>
Park ==
    /\ ~parked /\ left = 0 /\ arrived > done
    /\ parked' = TRUE /\ alarm' = ~NoAlarm
    /\ UNCHANGED <<left,reserve,controls,fuel,arrived,done,skipped>>
Control ==
    /\ reserve > 0 /\ reserve' = reserve - 1 /\ controls' = controls + 1
    /\ UNCHANGED <<arrived,done,skipped>>
    /\ \/ UNCHANGED <<fuel,left,parked,alarm>>
       \/ /\ left = 0 /\ (fuel = 0 \/ SecondRefill)
          /\ fuel' = fuel + 1 /\ left' = 1 /\ parked' = FALSE /\ alarm' = FALSE
\* Observe elapsed periods on a fresh visit, or wake the waiting CPU.
Refresh ==
    /\ (parked /\ alarm) \/ (~parked /\ skipped = 0)
    /\ skipped' \in 1..3
    /\ left' = IF BankPeriods THEN skipped' ELSE 1
    /\ reserve' = 2 /\ controls' = 0 /\ fuel' = 0 /\ parked' = FALSE
    /\ alarm' = (TickIdle /\ arrived = done)
    /\ UNCHANGED <<arrived,done>>
Next == Arrive \/ Dispatch \/ Park \/ Control \/ Refresh
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Demand == alarm => parked /\ arrived > done
Independent == reserve + controls = 2
SingleRenewal == fuel <= 1
Capped == left <= 1
Drained == <>(done = 3)
==========================================================================
