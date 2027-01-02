------------------------------- MODULE Web -------------------------------
EXTENDS Naturals
\* Two admitted TCP connections, after SYN. A complete request consists
\* of two in-order parts. A duplicated part can only replay cached output.
CONSTANTS AppendAgain, DispatchAgain, SwapReply, Overrun, UseLatest, RewriteCache
VARIABLES cursor, saved, calls, delivered, window, count, head, first, pin, rendered
vars == <<cursor,saved,calls,delivered,window,count,head,first,pin,rendered>>
Clients == {1,2}
Init == /\ cursor = [c \in Clients |-> 0]
        /\ saved = cursor /\ calls = cursor /\ delivered = cursor
        /\ head = 1 /\ first = cursor /\ pin = cursor /\ rendered = cursor
        /\ window = 0 /\ count = 0
Input(c,i) ==
    LET accept == cursor[c] < 2 /\ (i = cursor[c] \/ AppendAgain)
        finish == accept /\ cursor[c] = 1
        invoke == finish \/ (DispatchAgain /\ cursor[c] = 2)
    IN
    /\ calls[c] < 2
    /\ first' = IF accept /\ cursor[c] = 0 THEN [first EXCEPT ![c] = head] ELSE first
    /\ pin' = IF finish THEN [pin EXCEPT ![c] = 0]
               ELSE IF accept THEN [pin EXCEPT ![c] = head] ELSE pin
    /\ rendered' = IF finish THEN [rendered EXCEPT ![c] = IF UseLatest THEN head ELSE pin[c]]
                   ELSE rendered
    /\ UNCHANGED head
    /\ cursor' = IF accept THEN [cursor EXCEPT ![c] = @+1] ELSE cursor
    /\ delivered' = IF accept /\ i = cursor[c]
                    THEN [delivered EXCEPT ![c] = @+1] ELSE delivered
    /\ calls' = IF invoke THEN [calls EXCEPT ![c] = @+1] ELSE calls
    /\ saved' = IF invoke THEN [saved EXCEPT ![c] = IF SwapReply THEN 3-c ELSE c] ELSE saved
    /\ UNCHANGED <<window,count>>
Send(c,w) ==
    /\ saved[c] # 0 /\ window' = w
    /\ count' = IF Overrun THEN 2 ELSE w
    /\ UNCHANGED <<cursor,saved,calls,delivered,head,first,pin,rendered>>
Publish ==
    /\ head < 4 /\ head' = head + 1
    /\ rendered' = IF RewriteCache
                   THEN [c \in Clients |-> IF cursor[c] = 2 THEN head' ELSE rendered[c]]
                   ELSE rendered
    /\ UNCHANGED <<cursor,saved,calls,delivered,window,count,first,pin>>
Next == (\E c \in Clients : (\E i \in 0..1 : Input(c,i)) \/ (\E w \in 0..2 : Send(c,w)))
        \/ Publish \/ UNCHANGED vars
Spec == Init /\ [][Next]_vars
Ordered == cursor = delivered
Single == \A c \in Clients : calls[c] = IF cursor[c] = 2 THEN 1 ELSE 0
OwnReply == \A c \in Clients : saved[c] \in {0,c}
Bounded == count <= window
Pinned == \A c \in Clients :
    /\ pin[c] = (IF cursor[c] = 1 THEN first[c] ELSE 0)
    /\ rendered[c] = (IF cursor[c] = 2 THEN first[c] ELSE 0)
=============================================================================
