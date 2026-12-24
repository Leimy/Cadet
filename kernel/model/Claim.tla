------------------------------ MODULE Claim ------------------------------
EXTENDS Naturals
\* Machine.Send and detached Stop, projected onto two worker CPUs and two
\* runnable children. The trap lock serializes updates. A wake can be late.
\* CPU 0 submits requests and never appears in the worker set.
CONSTANTS IgnoreActor, IgnoreCPU
CPUs == 1..2
Actors == 1..2
VARIABLES target, running, executing
vars == <<target, running, executing>>

Init ==
    /\ target = [c \in CPUs |-> 0]
    /\ running = {}
    /\ executing = {}

\* Reserve the frame before waking the CPU. Rejected requests stutter.
Send(c, a) ==
    /\ IgnoreCPU \/ target[c] = 0
    /\ IgnoreActor \/ a \notin running
    /\ target' = [target EXCEPT ![c] = a]
    /\ running' = running \cup {a}
    /\ UNCHANGED executing

Resume(c) ==
    /\ target[c] # 0 /\ c \notin executing
    /\ executing' = executing \cup {c}
    /\ UNCHANGED <<target, running>>

\* Only a saved turn releases its assignment. The child may run again.
Stop(c) ==
    /\ c \in executing
    /\ executing' = executing \ {c}
    /\ running' = running \ {target[c]}
    /\ target' = [target EXCEPT ![c] = 0]

Next == \E c \in CPUs : Resume(c) \/ Stop(c) \/ (\E a \in Actors : Send(c,a))
Spec == Init /\ [][Next]_vars

Exclusive == \A c,d \in CPUs : (target[c] # 0 /\ target[c] = target[d]) => c = d
NoDisplacement == running = {target[c] : c \in CPUs} \ {0}
Reserved == \A c \in executing : target[c] # 0
============================================================================
