--------------------------- MODULE Station ---------------------------
EXTENDS Naturals, FiniteSets
\* One parent, two possible workers, two boots and up to three offers.
\* Authentication is abstract: a verified record carries its actual
\* peer and a unique connection generation. Pairing survives a restart.
VARIABLES boot, issued, pending, active, accepted, count
vars == <<boot, issued, pending, active, accepted, count>>
Pin == 1
Init == /\ boot = 1 /\ issued = 0 /\ pending = 0 /\ active = 0
        /\ accepted = {} /\ count = 0
Offer(peer) ==
    /\ peer = Pin /\ issued < 3
    /\ issued' = issued + 1 /\ pending' = issued'
    /\ UNCHANGED <<boot, active, accepted, count>>
Restart ==
    /\ boot = 1 /\ boot' = 2 /\ pending' = 0 /\ active' = 0
    /\ UNCHANGED <<issued, accepted, count>>
\* A candidate can only start with record one. Prior sessions retain no
\* authority on restart. A duplicate offer alone cannot publish.
Request(peer, generation, number) ==
    /\ peer = Pin
    /\ (generation = pending /\ number = 1)
       \/ (generation = active /\ number = count + 1)
    /\ active' = generation /\ count' = number
    /\ pending' = IF generation = pending THEN 0 ELSE pending
    /\ accepted' = accepted \cup {<<peer,boot,generation,number>>}
    /\ UNCHANGED <<boot, issued>>
Next == Restart \/ (\E p \in 1..2: Offer(p))
        \/ (\E p \in 1..2, g \in 1..3, n \in 1..2: Request(p,g,n))
        \/ UNCHANGED vars
Pinned == \A r \in accepted: r[1] = Pin
Fresh == \A r \in accepted: r[2] < boot =>
            (r[3] # active /\ r[3] # pending)
OneBoot == \A r,t \in accepted: r[3] = t[3] => r[2] = t[2]
Ordered == \A r \in accepted: r[4] = 2 => <<r[1], r[2], r[3], 1>> \in accepted
======================================================================
