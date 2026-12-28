------------------------------ MODULE Widgets ------------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS Stock, Limit, Revive, DoubleClose, DoubleSale, Timeout, SplitClose, Reissue
\* One trusted owner. Issued grants can be delivered repeatedly, even after
\* compaction. booked includes Station sales and settled warehouse sales.
VARIABLES gen, held, booked, grants, epoch, phase, spent, orders, ack, tickets, minted
publication == <<tickets, minted>>
origin == <<gen, held, booked, grants, publication>>
wallet == <<epoch, phase, spent>>

Init == /\ gen = 1 /\ held = 0 /\ booked = 0 /\ grants = {}
        /\ epoch = 0 /\ phase = "empty" /\ spent = 0
        /\ orders = {} /\ ack = FALSE /\ tickets = {} /\ minted = 0

Issue == /\ phase = "empty" /\ held = 0 /\ gen <= Limit
         /\ \E n \in 1..Stock :
              /\ booked + n <= Stock
              /\ held' = n /\ grants' = grants \cup {<<gen, n>>}
         /\ UNCHANGED <<gen, booked, wallet, orders, ack, publication>>
Install == /\ phase = "empty"
           /\ \E g \in grants :
                /\ (g[1] > epoch \/ Revive)
                /\ epoch' = g[1] /\ phase' = "active"
           /\ UNCHANGED <<origin, spent, orders, ack>>
\* One widget per order. orders is a ghost set of actual sales, preserved
\* across crashes. Stale sends and rejected retries have no durable effect.
Sell == /\ phase = "active"
        /\ \E g \in grants : g[1] = epoch /\ spent < g[2]
        /\ \E id \in 1..Stock :
             /\ (id = spent+1 \/ (DoubleSale /\ id = spent))
             /\ orders' = orders \cup {<<epoch, id>>}
        /\ spent' = spent + 1
        /\ UNCHANGED <<origin, epoch, phase, ack>>
Counter == /\ booked + held < Stock
           /\ orders' = orders \cup {<<0, booked+1>>} /\ booked' = booked + 1
           /\ UNCHANGED <<gen, held, grants, wallet, ack, publication>>
Seal == /\ phase = "active" /\ phase' = "sealed"
        /\ UNCHANGED <<origin, epoch, spent, orders, ack>>
\* Reservation and dispatch only change contents at these keys.
Batch == {<<epoch, i>> : i \in 1..spent}
Close == /\ phase = "sealed" /\ epoch = gen /\ held > 0
         /\ gen' = gen+1 /\ booked' = booked+spent /\ held' = 0 /\ ack' = TRUE
         /\ tickets' = IF SplitClose THEN tickets ELSE tickets \cup Batch
         /\ minted' = minted + spent
         /\ UNCHANGED <<grants, wallet, orders>>
Retry == /\ phase = "sealed" /\ epoch+1 = gen /\ held = 0
         /\ booked' = IF DoubleClose THEN booked+spent ELSE booked
         /\ minted' = IF Reissue THEN minted + spent ELSE minted
         /\ ack' = TRUE /\ UNCHANGED <<gen, held, grants, wallet, orders, tickets>>
CrashOrLoss == /\ ack' = FALSE /\ UNCHANGED <<origin, wallet, orders>>
Compact == /\ ack /\ phase' = "empty" /\ spent' = 0 /\ ack' = FALSE
           /\ UNCHANGED <<origin, epoch, orders>>
Abandon == /\ Timeout /\ held > 0 /\ held' = 0 /\ gen' = gen+1
           /\ UNCHANGED <<booked, grants, wallet, orders, ack, publication>>
Next == Issue \/ Install \/ Counter \/ Sell \/ Seal \/ Close \/ Retry
        \/ CrashOrLoss \/ Compact \/ Abandon

Backed == phase = "active" => (epoch = gen /\ held > 0 /\ spent <= held)
Conserved == Cardinality(orders) = booked + (IF epoch = gen THEN spent ELSE 0)
Published == tickets = {o \in orders : o[1] > 0 /\ o[1] < gen}
             /\ Cardinality(tickets) = minted
Capacity == booked + held <= Stock /\ Cardinality(orders) <= Stock
=============================================================================
