------------------------------ MODULE Idle ------------------------------
EXTENDS Naturals
\* Two control bytes request receipts for the same future frame.
\* A level interrupt and the last actor completion can each request a
\* visit while another CPU is between checking the issuer and yielding.
\* No timer, traffic after that frame, or periodic visit.
CONSTANTS LoseVisit, SkipSerialArm, EarlyReceipt, EdgeOnly
VARIABLES sent, irq, read, replies, armed, frame, gate, pc
vars == <<sent,irq,read,replies,armed,frame,gate,pc>>

Init ==
    /\ sent = 0 /\ irq = 0 /\ read = 0 /\ replies = 0
    /\ armed = TRUE /\ frame = FALSE
    /\ gate = "vacant" /\ pc = "idle"

\* A racing exchange either claims an idle service or leaves a recheck.
Visit ==
    /\ gate' = IF LoseVisit /\ gate # "vacant" THEN gate ELSE "recheck"
    /\ pc' = IF gate = "vacant" THEN "enter" ELSE pc

Input ==
    /\ sent < 2 /\ sent' = sent + 1
    /\ UNCHANGED <<irq,read,replies,armed,frame,gate,pc>>

Interrupt ==
    /\ armed /\ sent > read /\ armed' = FALSE /\ irq' = irq + 1
    /\ Visit
    /\ UNCHANGED <<sent,read,replies,frame>>

Complete ==
    /\ ~frame /\ frame' = TRUE /\ Visit
    /\ UNCHANGED <<sent,irq,read,replies,armed>>

Enter ==
    /\ pc = "enter" /\ gate' = "visiting" /\ pc' = "receive"
    /\ UNCHANGED <<sent,irq,read,replies,armed,frame>>

Receive ==
    /\ pc = "receive" /\ read' = irq /\ pc' = "check"
    /\ UNCHANGED <<sent,irq,replies,armed,frame,gate>>

Check ==
    /\ pc = "check" /\ pc' = "yield"
    /\ IF read > replies /\ (frame \/ EarlyReceipt)
          THEN /\ replies' = replies + 1
               /\ armed' = (~SkipSerialArm /\ (~EdgeOnly \/ sent = read))
          ELSE UNCHANGED <<replies,armed>>
    /\ UNCHANGED <<sent,irq,read,frame,gate>>

Yield ==
    /\ pc = "yield"
    /\ IF gate = "recheck"
          THEN /\ pc' = "enter" /\ UNCHANGED gate
          ELSE /\ pc' = "idle" /\ gate' = "vacant"
    /\ UNCHANGED <<sent,irq,read,replies,armed,frame>>

Next == Input \/ Interrupt \/ Complete \/ Enter \/ Receive \/ Check \/ Yield
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)
Ordered == replies <= read /\ read <= irq /\ irq <= sent /\ irq <= replies + 1
Earned == replies > 0 => frame
Settled == <>(replies = 2 /\ armed /\ gate = "vacant")
==========================================================================
