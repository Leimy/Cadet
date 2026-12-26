----------------------------- MODULE Retire -----------------------------
EXTENDS Naturals
\* A writable descriptor is outstanding when the driver dies. A host
\* connection has a different lifetime from the device queue.
CONSTANTS FreeOnDeath, FreeOnTimeout, SkipScrub, ReusePort
VARIABLES phase, pending, ack, dirty, port, delivered
vars == <<phase, pending, ack, dirty, port, delivered>>
Init ==
    /\ phase = "live" /\ pending = TRUE /\ ack = FALSE /\ dirty = TRUE
    /\ port = 1 /\ delivered = 0

Die ==
    /\ phase = "live"
    /\ phase' = IF FreeOnDeath THEN "free" ELSE "held"
    /\ UNCHANGED <<pending, ack, dirty, port, delivered>>

Complete ==
    /\ pending /\ ~ack /\ pending' = FALSE /\ dirty' = TRUE
    /\ UNCHANGED <<phase, ack, port, delivered>>

Request ==
    /\ phase = "held" /\ phase' = "resetting"
    /\ UNCHANGED <<pending, ack, dirty, port, delivered>>

Timeout ==
    /\ phase = "resetting"
    /\ phase' = IF FreeOnTimeout THEN "free" ELSE "resetting"
    /\ UNCHANGED <<pending, ack, dirty, port, delivered>>

\* Trusted VirtIO semantics of status = 0 after a driver reset.
Ack ==
    /\ phase = "resetting" /\ phase' = "stopped" /\ ack' = TRUE /\ pending' = FALSE
    /\ UNCHANGED <<dirty, port, delivered>>

Scrub ==
    /\ phase = "stopped" /\ phase' = "free" /\ dirty' = (SkipScrub /\ dirty)
    /\ UNCHANGED <<pending, ack, port, delivered>>

Replace ==
    /\ phase = "free" /\ phase' = "new" /\ port' = IF ReusePort THEN 1 ELSE 2
    /\ UNCHANGED <<pending, ack, dirty, delivered>>

\* Even after reset, either connection might place a packet on the NEW ring.
Receive(p) ==
    /\ phase = "new"
    /\ delivered' = IF port = p THEN p ELSE delivered
    /\ UNCHANGED <<phase, pending, ack, dirty, port>>

Next == Die \/ Complete \/ Request \/ Timeout \/ Ack \/ Scrub \/ Replace
        \/ Receive(1) \/ Receive(2)
Spec == Init /\ [][Next]_vars
Quarantine == phase \in {"free", "new"} => (ack /\ ~pending)
Erased == phase = "free" => ~dirty
Fresh == delivered # 1
=========================================================================
