---------------------------- MODULE Routes ----------------------------
EXTENDS Naturals, Sequences
\* Desktops A and B share a virtual UDP port. C replaces A. Replies can
\* arrive after detach, in either order, more than once, or never.
CONSTANTS Recycle, KeepRoute, CrossRoute
VARIABLES live, pending, sent, wrong
vars == <<live,pending,sent,wrong>>
Clients == {"A","B","C"}
Address(k) == IF Recycle THEN (k % 2) + 1 ELSE k

Init == /\ live = {"A","B"}
        /\ pending = [c \in Clients |-> 0]
        /\ sent = <<>>
        /\ wrong = FALSE
Send(c) ==
    /\ c \in live /\ pending[c] = 0 /\ Len(sent) < 4
    /\ sent' = Append(sent,c)
    /\ pending' = [pending EXCEPT ![c] = Len(sent)+1]
    /\ UNCHANGED <<live,wrong>>
Replace ==
    /\ "A" \in live
    /\ live' = {"B","C"}
    /\ pending' = IF KeepRoute THEN pending ELSE [pending EXCEPT !["A"] = 0]
    /\ UNCHANGED <<sent,wrong>>
Receive(c,k) ==
    /\ pending[c] # 0
    /\ Address(pending[c]) = Address(k) \/ CrossRoute
    /\ pending' = [pending EXCEPT ![c] = 0]
    /\ wrong' = (wrong \/ c \notin live \/ pending[c] # k \/ sent[k] # c)
    /\ UNCHANGED <<live,sent>>
Next == Replace \/ (\E c \in Clients : Send(c) \/ (\E k \in DOMAIN sent : Receive(c,k)))
Spec == Init /\ [][Next]_vars
Matched == ~wrong
=======================================================================
