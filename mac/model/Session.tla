----------------------------- MODULE Session -----------------------------
EXTENDS Naturals
\* One outstanding batch. Both a pull from stdin and a write to stdout
\* consume one worker operation. A yield commits it for the coordinator.
CONSTANTS MintCredit, ForgetReply, SkipBatch, AllowStale
VARIABLES id, phase, credit, committed, cached, effects, stale
vars == <<id, phase, credit, committed, cached, effects, stale>>
Init ==
    /\ id = 1 /\ phase = "run" /\ credit = 2
    /\ committed = 0 /\ cached = 0 /\ effects = 0 /\ stale = FALSE

Apply ==
    /\ phase = "run" /\ committed < 3
    /\ phase' = "answered" /\ cached' = committed + 1
    /\ effects' = IF cached = committed + 1 THEN effects ELSE effects + 1
    /\ UNCHANGED <<id, credit, committed, stale>>

Yield ==
    /\ phase = "answered" /\ committed' = committed + 1 /\ phase' = "run"
    /\ UNCHANGED <<id, credit, cached, effects, stale>>

\* A fault may happen before delivery or after the worker saw the batch.
Fault ==
    /\ phase # "dead" /\ id < 3 /\ committed < 3
    /\ phase' = "dead" /\ credit' = credit - 1
    /\ UNCHANGED <<id, committed, cached, effects, stale>>

Replace ==
    /\ phase = "dead" /\ phase' = "run" /\ id' = id + 1
    /\ credit' = IF MintCredit THEN 2 ELSE credit
    /\ cached' = IF ForgetReply THEN committed ELSE cached
    /\ committed' = IF SkipBatch THEN committed + 1 ELSE committed
    /\ UNCHANGED <<effects, stale>>

DelayedKill ==
    /\ stale' = (AllowStale /\ id > 1)
    /\ UNCHANGED <<id, phase, credit, committed, cached, effects>>

Next == Apply \/ Yield \/ Fault \/ Replace \/ DelayedKill
Spec == Init /\ [][Next]_vars
NoRefund == credit + id + (IF phase = "dead" THEN 1 ELSE 0) = 3
AtMostOnce == effects <= committed + 1
NoGap == committed <= effects
Fresh == ~stale
=========================================================================
