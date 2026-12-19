--------------------------- MODULE Donation ---------------------------
EXTENDS Naturals, FiniteSets
CONSTANTS CheckTicket, RefundOnCancel
Calls == 1..2
Kinds == {"cancel", "inner", "outer"}
VARIABLES phase, root, sent, pending, done, credit, spent, stale
vars == <<phase, root, sent, pending, done, credit, spent, stale>>
Init ==
    /\ phase = "idle" /\ root = 0 /\ sent = {} /\ pending = {}
    /\ done = {} /\ credit = 12 /\ spent = 0 /\ stale = FALSE

Charge == /\ credit > 0 /\ credit' = credit - 1 /\ spent' = spent + 1
Call ==
    /\ phase = "idle" /\ root < 2
    /\ root' = root + 1 /\ phase' = "mux" /\ Charge
    /\ UNCHANGED <<sent, pending, done, stale>>
Forward ==
    /\ phase = "mux" /\ phase' = "compiler" /\ Charge
    /\ UNCHANGED <<root, sent, pending, done, stale>>
CanAccept(k) ==
    CASE k = "cancel" -> phase # "idle"
      [] k = "inner" -> phase = "compiler"
      [] k = "outer" -> phase = "returning"

\* A delayed event may still be pending after the original chain closes.
Send(k) ==
    LET e == <<root, k>> IN
    /\ CanAccept(k) /\ e \notin sent
    /\ sent' = sent \cup {e} /\ pending' = pending \cup {e}
    /\ UNCHANGED <<phase, root, done, credit, spent, stale>>
Deliver(e) ==
    LET k == e[2]
        accept == CanAccept(k) /\ (~CheckTicket \/ e[1] = root)
        close == accept /\ k # "inner"
    IN /\ pending' = pending \ {e}
       /\ phase' = IF close THEN "idle" ELSE IF accept THEN "returning" ELSE phase
       /\ done' = IF close THEN done \cup {e} ELSE done
       /\ stale' = (stale \/ (accept /\ e[1] # root))
       /\ spent' = spent + 1 /\ credit > 0
       /\ credit' = IF close /\ k = "cancel" /\ RefundOnCancel THEN credit ELSE credit - 1
       /\ UNCHANGED <<root, sent>>
Next == Call \/ Forward \/ (\E k \in Kinds : Send(k)) \/ (\E e \in pending : Deliver(e))
Spec == Init /\ [][Next]_vars
NoStale == ~stale
Conserved == credit + spent = 12
Once == \A i \in Calls :
          Cardinality({e \in done : e[1] = i}) =
            (IF i < root \/ (i = root /\ phase = "idle") THEN 1 ELSE 0)
========================================================================
