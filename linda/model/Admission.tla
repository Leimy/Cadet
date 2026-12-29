---------------------------- MODULE Admission ----------------------------
EXTENDS Naturals
\* The pairing authenticates a single intent. Abstract successful verification
\* by exact equality. The host is trusted to create distinct boot sessions.
CONSTANTS KeepSession, SkipMode, SkipParent, SkipChild, RepeatJob
VARIABLES session, uses, wrong
Init == /\ session = 0 /\ uses = 0 /\ wrong = FALSE
Restart == /\ session = 0 /\ session' = 1 /\ uses' = 0 /\ UNCHANGED wrong
Request(mode, parent, child) ==
    /\ (uses = 0 \/ RepeatJob)
    /\ (session = 0 \/ KeepSession)
    /\ (mode = 5 \/ SkipMode) /\ (parent = 1 \/ SkipParent) /\ (child = 2 \/ SkipChild)
    /\ uses' = uses + 1 /\ UNCHANGED session
    /\ wrong' = (session # 0 \/ mode # 5 \/ parent # 1 \/ child # 2)
Next == Restart \/ (\E m \in {4,5}, p \in {1,3}, c \in {2,4}: Request(m,p,c))
        \/ UNCHANGED <<session, uses, wrong>>
Exact == ~wrong
Once == uses <= 1
==========================================================================
