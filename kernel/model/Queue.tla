---------------------------- MODULE Queue -----------------------------
EXTENDS Naturals, FiniteSets
\* The ingress CPU and the home scheduler take no steps. Two peers
\* race for a sender and its sleeping receiver. A failed probe may
\* finish after a signal. Each successful Run costs one abstract tick.
CONSTANTS IgnoreHeld, DropRecheck, BillMiss, RequireHome
Peers == 2..3
Jobs == 1..2
VARIABLES ready, claim, phase, turns, paid
vars == <<ready, claim, phase, turns, paid>>
Held == {claim[c] : c \in Peers} \ {0}
Awake == (IF turns[1] < 2 THEN {1} ELSE {})
         \cup (IF turns[1] > 0 /\ turns[2] = 0 THEN {2} ELSE {})
Quiet == ready = {} /\ Held = {}

Init ==
    /\ ready = Jobs
    /\ claim = [c \in Peers |-> 0]
    /\ phase = [c \in Peers |-> "idle"]
    /\ turns = [j \in Jobs |-> 0]
    /\ paid = turns

\* Atomic compare-and-swap. Failed comparisons stutter.
Take(c,j) ==
    /\ ~RequireHome \/ turns[1] = 0
    /\ claim[c] = 0 /\ j \in ready
    /\ IgnoreHeld \/ j \notin Held
    /\ ready' = ready \ {j}
    /\ claim' = [claim EXCEPT ![c] = j]
    /\ phase' = [phase EXCEPT ![c] = "claimed"]
    /\ UNCHANGED <<turns, paid>>

Run(c) ==
    LET j == claim[c] IN
    /\ phase[c] = "claimed"
    /\ turns' = IF j \in Awake THEN [turns EXCEPT ![j] = @ + 1] ELSE turns
    /\ paid' = IF j \in Awake \/ BillMiss THEN [paid EXCEPT ![j] = @ + 1] ELSE paid
    /\ phase' = [phase EXCEPT ![c] = IF j \in Awake THEN "ran" ELSE "miss"]
    /\ UNCHANGED <<ready, claim>>

Finish(c) ==
    /\ phase[c] \in {"ran", "miss"}
    /\ ready' = IF phase[c] = "ran" THEN Jobs
                ELSE IF DropRecheck THEN ready \ {claim[c]} ELSE ready
    /\ claim' = [claim EXCEPT ![c] = 0]
    /\ phase' = [phase EXCEPT ![c] = "idle"]
    /\ UNCHANGED <<turns, paid>>

Step == \E c \in Peers : Run(c) \/ Finish(c) \/ (\E j \in Jobs : Take(c,j))
Next == Step \/ (Quiet /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Step)
Exclusive == claim[2] = 0 \/ claim[2] # claim[3]
Accounted == paid = turns
Drained == Quiet => Awake = {}
Progress == ~Quiet => ENABLED Step
Completion == <>Quiet
=======================================================================
