------------------------------ MODULE Merge ------------------------------
EXTENDS Naturals
\* Frame 0 is the common base. Frames 1 and 2 are the sibling edits.
CONSTANTS InPlace, PreferRight, WrongBit, ForgetAlternate
VARIABLES lk, rk, saved, mem, held, phase, cursor, bits, bad
vars == <<lk,rk,saved,mem,held,phase,cursor,bits,bad>>
Keys == {0,1}
Words == {0,1}
Page == [Words -> 0..2]
Zero == [j \in Words |-> 0]
Init == /\ lk \in Keys /\ rk \in Keys
        /\ saved \in [0..2 -> Page] /\ saved[0] = Zero
        /\ mem = saved /\ held = {1,2} /\ phase = "scan"
        /\ cursor = 0 /\ bits = {} /\ bad = 2
L(k,j) == IF k = lk THEN saved[1][j] ELSE 0
R(k,j) == IF k = rk THEN saved[2][j] ELSE 0
Clash(k,j) == L(k,j) # 0 /\ R(k,j) # 0 /\ L(k,j) # R(k,j)
Expected(k,j) == IF L(k,j) # 0 THEN L(k,j) ELSE R(k,j)
Source(k,j) == IF k = lk THEN (IF lk = rk /\ j \in bits THEN 2 ELSE 1)
               ELSE IF k = rk THEN 2 ELSE 0
Scan ==
    /\ phase = "scan"
    /\ IF lk # rk \/ cursor = 2
       THEN /\ phase' = "joined"
            /\ mem' = IF InPlace THEN [mem EXCEPT ![1] = saved[2]] ELSE mem
            /\ UNCHANGED <<bits,cursor,bad>>
       ELSE IF Clash(lk,cursor) /\ ~PreferRight
            THEN /\ phase' = "conflict" /\ bad' = cursor
                 /\ UNCHANGED <<mem,bits,cursor>>
            ELSE /\ cursor' = cursor+1
                 /\ bits' = IF (mem[1][cursor] = 0 /\ mem[2][cursor] # 0)
                               \/ (PreferRight /\ Clash(lk,cursor))
                            THEN bits \cup {IF WrongBit THEN 1-cursor ELSE cursor}
                            ELSE bits
                 /\ UNCHANGED <<mem,phase,bad>>
    /\ UNCHANGED <<lk,rk,saved,held>>
Close(f) ==
    /\ phase = "joined" /\ f \in held
    /\ held' = held \ {f}
    /\ UNCHANGED <<lk,rk,saved,mem,phase,cursor,bits,bad>>
Reuse(f) ==
    /\ phase = "joined" /\ f \notin held
    /\ (ForgetAlternate /\ lk = rk /\ f = 2)
       \/ (\A k \in Keys, j \in Words : Source(k,j) # f)
    /\ mem' = [mem EXCEPT ![f] = [j \in Words |-> 3]]
    /\ UNCHANGED <<lk,rk,saved,held,phase,cursor,bits,bad>>
Next == Scan \/ (\E f \in {1,2} : Close(f) \/ Reuse(f)) \/ UNCHANGED vars
Spec == Init /\ [][Next]_vars
Originals == \A f \in held \cup {0} : mem[f] = saved[f]
Atomic == /\ (phase = "joined" => \A k \in Keys, j \in Words : ~Clash(k,j))
          /\ (phase = "conflict" => Clash(lk,bad) /\ (\A j \in Words : j < bad => ~Clash(lk,j)))
Agreement == phase = "joined" => \A k \in Keys, j \in Words :
    mem[Source(k,j)][j] = Expected(k,j)
=============================================================================
