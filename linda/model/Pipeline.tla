--------------------------- MODULE Pipeline ---------------------------
EXTENDS Naturals
CONSTANTS PrematureReuse, WrongSlot, ForgetTail
Lanes == 1..2
Slots == 1..2
Jobs == 1..4
VARIABLES cursor, running, buffer, owed, retired
Init == /\ cursor = 1 /\ owed = {} /\ retired = FALSE
        /\ running = [l \in Lanes |-> 0]
        /\ buffer = [s \in Slots |-> 0]
Launch(l) ==
    /\ cursor \in Jobs /\ running[l] = 0
    /\ running' = [running EXCEPT ![l] = cursor]
    /\ cursor' = cursor + 1
    /\ UNCHANGED <<buffer, owed, retired>>
\* A copy releases just this lane. The slot remains live until its receipt.
Copy(l, s) ==
    /\ running[l] # 0 /\ (PrematureReuse \/ buffer[s] = 0)
    /\ buffer' = [buffer EXCEPT ![s] = running[l]]
    /\ owed' = owed \cup {running[l]}
    /\ running' = [running EXCEPT ![l] = 0]
    /\ UNCHANGED <<cursor, retired>>
Ack(s) ==
    /\ buffer[s] \in owed
    /\ owed' = owed \ {buffer[s]}
    /\ buffer' = [buffer EXCEPT ![IF WrongSlot THEN 3-s ELSE s] = 0]
    /\ UNCHANGED <<cursor, running, retired>>
Finish ==
    /\ cursor = 5 /\ (\A l \in Lanes : running[l] = 0)
    /\ (ForgetTail \/ owed = {}) /\ retired' = TRUE
    /\ UNCHANGED <<cursor, running, buffer, owed>>
Next == Finish \/ (\E l \in Lanes : Launch(l))
        \/ (\E l \in Lanes, s \in Slots : Copy(l, s)) \/ (\E s \in Slots : Ack(s))
Intact == \A job \in owed : \E s \in Slots : buffer[s] = job
Drained == retired => owed = {}
====================================================================
