--------------------------- MODULE Pipeline ---------------------------
EXTENDS Naturals
CONSTANTS PrematureReuse, WrongBank, ForgetTail
\* Each lane represents a released writer group. A wave can start
\* with two banks outstanding. It cannot copy into a bank it still owes.
Lanes == 1..2
Bank(w) == IF WrongBank THEN 0 ELSE w % 2
Slot(w, l) == <<Bank(w), l>>
VARIABLES wave, ready, bank, owed, retired
Init == /\ wave = 1 /\ ready = {} /\ owed = {} /\ retired = FALSE
        /\ bank = [slot \in (0..1) \X Lanes |-> 0]
Copy(l) ==
    /\ wave <= 4 /\ l \notin ready
    /\ PrematureReuse \/ (\A row \in owed : row[1] + 2 # wave)
    /\ bank' = [bank EXCEPT ![Slot(wave, l)] = wave]
    /\ owed' = owed \cup {<<wave, l>>}
    /\ ready' = ready \cup {l}
    /\ UNCHANGED <<wave, retired>>
Advance ==
    /\ ready = Lanes /\ wave' = wave + 1 /\ ready' = {}
    /\ UNCHANGED <<bank, owed, retired>>
Ack(row) ==
    /\ owed' = owed \ {row}
    /\ UNCHANGED <<wave, ready, bank, retired>>
Finish ==
    /\ wave = 5 /\ (ForgetTail \/ owed = {}) /\ retired' = TRUE
    /\ UNCHANGED <<wave, ready, bank, owed>>
Next == Advance \/ Finish \/ (\E l \in Lanes : Copy(l)) \/ (\E row \in owed : Ack(row))
Intact == \A row \in owed : bank[Slot(row[1], row[2])] = row[1]
Drained == retired => owed = {}
====================================================================
