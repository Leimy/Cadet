-------------------------- MODULE Withdrawal ----------------------------
EXTENDS Naturals
CONSTANTS Stale, BlindDrop, LateBind, DoubleRefund
VARIABLES peer, phase, slot, notice, wakes, chosen, extra
vars == <<peer, phase, slot, notice, wakes, chosen, extra>>

\* CPU 0 runs the build. CPU 3 is a queued urgent caller.
\* CPU 2 may also be urgent. extra represents one abstract interval of
\* continued execution on the build's grant during interrupt delivery.
Init == /\ peer \in BOOLEAN /\ phase = "build" /\ slot = "queued"
        /\ notice = "none" /\ wakes = 0 /\ chosen = "none" /\ extra = 0

Withdraw == /\ slot = "queued"
            /\ slot' = "withdrawing" /\ notice' = "pending"
            /\ UNCHANGED <<peer, phase, wakes, chosen, extra>>
Refund == /\ slot = "withdrawing" \/ (DoubleRefund /\ slot = "canceled" /\ wakes = 1)
          /\ slot' = "canceled" /\ wakes' = wakes + 1
          /\ UNCHANGED <<peer, phase, notice, chosen, extra>>
Continue == /\ phase = "build" /\ notice = "pending" /\ extra = 0
            /\ extra' = 1
            /\ UNCHANGED <<peer, phase, slot, notice, wakes, chosen>>
Interrupt == /\ notice = "pending"
             /\ notice' = "seen"
             /\ phase' = IF phase = "build" THEN "policy" ELSE phase
             /\ UNCHANGED <<peer, slot, wakes, chosen, extra>>
Decide == /\ phase = "policy"
          /\ chosen' = IF Stale \/ (peer /\ ~BlindDrop) THEN "build" ELSE "other"
          /\ phase' = "decided"
          /\ UNCHANGED <<peer, slot, notice, wakes, extra>>

\* Explore the boundary outside the timed fixture. If the build replies
\* first, CPU 0 and CPU 3 can compete for the queued slot. A late SGI
\* then has no interrupted build to charge.
Reply == /\ phase = "build" /\ phase' = "receive"
         /\ UNCHANGED <<peer, slot, notice, wakes, chosen, extra>>
Bind == /\ phase = "receive" /\ (slot = "queued" \/ LateBind)
        /\ slot' = "bound" /\ phase' = "accepted"
        /\ UNCHANGED <<peer, notice, wakes, chosen, extra>>

Next == Withdraw \/ Refund \/ Continue \/ Interrupt \/ Decide \/ Reply \/ Bind
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Exclusive == slot = "bound" => notice = "none"
Once == wakes <= 1
Recompute == chosen = "build" => peer
KeepBoost == chosen = "other" => ~peer
Progress == <>(phase = "accepted" \/
                (phase \in {"decided","receive"} /\ notice = "seen" /\ wakes = 1))
=========================================================================
