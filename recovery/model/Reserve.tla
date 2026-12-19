---------------------------- MODULE Reserve ----------------------------
EXTENDS Naturals
CONSTANTS Split, PerSlot, Retry
VARIABLES state, left, spent, fund, account
vars == <<state, left, spent, fund, account>>

Clients == {"A", "B"}
Slots == {"a1", "a2", "b"}
Owner(s) == IF s = "b" THEN "B" ELSE "A"
Key(s) == IF ~Split THEN "pool" ELSE IF PerSlot THEN s ELSE Owner(s)
Keys == {Key(s) : s \in Slots}
Init == /\ state = [i \in Clients |-> "free"]
        /\ left = [k \in Keys |-> IF Split THEN 2 ELSE 4]
        /\ spent = [i \in Clients |-> 0]
        /\ fund = 4
        /\ account = [i \in Clients |-> "none"]

Admit(s) == LET i == Owner(s) k == Key(s) IN
    /\ state[i] = "free" /\ left[k] > 0
    /\ state' = [state EXCEPT ![i] = "held"]
    /\ left' = [left EXCEPT ![k] = @ - 1]
    /\ account' = [account EXCEPT ![i] = k]
    /\ UNCHANGED <<spent, fund>>

Complete(i) ==
    /\ state[i] = "held"
    /\ state' = [state EXCEPT ![i] = "free"]
    /\ left' = [left EXCEPT ![account[i]] = @ + 1]
    /\ UNCHANGED <<account, spent, fund>>

Recover(i) ==
    /\ state[i] = "held" \/ (Retry /\ state[i] = "quarantine")
    /\ fund > 0
    /\ fund' = fund - 1
    /\ state' = [state EXCEPT ![i] = "repair"]
    /\ spent' = [spent EXCEPT ![i] = @ + 1]
    /\ UNCHANGED <<left, account>>

Finish(i) ==
    /\ state[i] = "repair"
    /\ \E outcome \in {"free", "quarantine"}:
           state' = [state EXCEPT ![i] = outcome]
    /\ UNCHANGED <<left, account, fund, spent>>

Next == (\E s \in Slots: Admit(s))
        \/ (\E i \in Clients: Complete(i) \/ Recover(i) \/ Finish(i))
Spec == Init /\ [][Next]_vars
Conserved == fund + spent["A"] + spent["B"] = 4
Protected == \A i \in Clients:
    spent[i] + (IF state[i] = "held" THEN 1 ELSE 0) <= 2
Backed == \A i \in Clients: state[i] = "held" => fund > 0
Shares == \A i \in Clients:
    left[i] + spent[i] + (IF state[i] = "held" THEN 1 ELSE 0) = 2
=========================================================================
