----------------------------- MODULE Vsock ------------------------------
EXTENDS Naturals
\* One split queue at a time. Ring positions start at the wrap boundary.
\* Pool-relative byte offsets. Completion lengths are device input.
CONSTANTS TrustLength, RepostEarly, UsePeerAddress
VARIABLES q, phase, head, addr, size, unread
vars == <<q, phase, head, addr, size, unread>>
Base(k) == CASE k = 0 -> 12288 [] k = 1 -> 28672 [] OTHER -> 10240
Max(k) == CASE k = 0 -> 16384 [] k = 1 -> 3852 [] OTHER -> 4
Init ==
    /\ q \in 0..2 /\ phase = "free" /\ head = 65535
    /\ addr = 0 /\ size = 0 /\ unread = 0

Post ==
    /\ phase = "free" \/ (RepostEarly /\ phase = "reading")
    /\ phase' = "posted" /\ head' = (head + 1) % 65536
    /\ addr' = IF UsePeerAddress THEN 32768 ELSE Base(q)
    /\ size' \in IF q = 1 THEN {44, 3852} ELSE {Max(q)}
    /\ UNCHANGED <<q, unread>>

Complete(n) ==
    /\ phase = "posted"
    /\ IF q = 0 /\ n > 44 /\ (n <= size \/ TrustLength)
          THEN phase' = "reading" /\ unread' = n - 44
          ELSE phase' = "done" /\ unread' = 0
    /\ UNCHANGED <<q, head, addr, size>>

Drain ==
    /\ phase = "reading" /\ unread' = 0 /\ phase' = "done"
    /\ UNCHANGED <<q, head, addr, size>>

Recycle ==
    /\ phase = "done" /\ head = 0 /\ q # 2
    /\ phase' = "free" /\ UNCHANGED <<q, head, addr, size, unread>>

Next == Post \/ (\E n \in {0, 43, 44, 45, 16384, 16385} : Complete(n))
        \/ Drain \/ Recycle \/ (phase = "done" /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars
Bounded == phase = "free" \/ (addr = Base(q) /\ size <= Max(q) /\ addr + size <= 32768)
Contained == unread > 0 => (q = 0 /\ unread + 44 <= size)
Exclusive == phase = "posted" => unread = 0
=========================================================================
