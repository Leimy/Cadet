----------------------------- MODULE Tree -----------------------------
EXTENDS Naturals
\* Overlay pages only. Frame 0 is the immutable base. Each new writer
\* stores its unique generation, so reuse is observable through old views.
CONSTANTS IgnorePin, PublishEarly, AcceptLate
VARIABLES slots, memory, last, writers, late, retired
vars == <<slots, memory, last, writers, late, retired>>
Keys == {1,2}
Slots == {1,2,3}
Frames == {1,2}
Blank == [k \in Keys |-> 0]
Empty == [kind |-> "free", id |-> 0, view |-> Blank, saved |-> Blank,
          scratch |-> 0, key |-> 0]
Init == /\ slots = [s \in Slots |-> IF s = 1 THEN
             [Empty EXCEPT !.kind = "sealed", !.id = 1] ELSE Empty]
        /\ memory = [f \in 0..2 |-> 0]
        /\ last = 1 /\ writers = {} /\ late = FALSE /\ retired = {}
Visible(n,f) == \E k \in Keys : n.view[k] = f
Unused(f) == \A n \in {slots[s] : s \in Slots} :
    n.scratch # f /\ ((IgnorePin /\ n.kind = "reader") \/ ~Visible(n,f))
Bind(p,s,k,f) ==
    /\ slots[p].kind = "sealed" /\ slots[s].kind = "free" /\ last < 4
    /\ f = 0 \/ Unused(f)
    /\ last' = last + 1
    /\ slots' = [slots EXCEPT ![s] = [slots[p] EXCEPT
         !.kind = IF f = 0 THEN "reader" ELSE "draft",
         !.id = last', !.scratch = f, !.key = k]]
    /\ memory' = IF f = 0 THEN memory ELSE [memory EXCEPT ![f] = last']
    /\ writers' = IF f = 0 THEN writers ELSE writers \cup {f}
    /\ UNCHANGED <<late, retired>>
Publish(s) ==
    LET n == slots[s] IN
    /\ n.kind = "draft"
    /\ writers' = IF PublishEarly THEN writers ELSE writers \ {n.scratch}
    /\ slots' = [slots EXCEPT ![s].kind = "sealed", ![s].scratch = 0,
                 ![s].view[n.key] = n.scratch, ![s].saved[n.key] = n.id]
    /\ UNCHANGED <<last,memory,late,retired>>
Release(s,g) ==
    LET n == slots[s] IN
    /\ n.kind # "free" /\ (n.id = g \/ (AcceptLate /\ <<s,g>> \in retired /\ n.kind = "sealed"))
    /\ retired' = IF n.kind = "sealed" THEN retired \cup {<<s,n.id>>} ELSE retired
    /\ late' = (g # n.id)
    /\ writers' = writers \ {n.scratch}
    /\ slots' = [slots EXCEPT ![s] = Empty]
    /\ UNCHANGED <<last,memory>>
Next == \/ \E s \in Slots :
             \/ Publish(s)
             \/ \E g \in 1..last : Release(s,g)
             \/ \E p \in Slots, k \in Keys, f \in 0..2 : Bind(p,s,k,f)
        \/ UNCHANGED vars
Spec == Init /\ [][Next]_vars
Preserved == \A s \in Slots, k \in Keys :
    memory[slots[s].view[k]] = slots[s].saved[k]
Retired == \A s \in Slots : \A f \in writers : ~Visible(slots[s],f)
Current == ~late
=======================================================================
