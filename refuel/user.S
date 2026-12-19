// X1 is a protected slot, X2 a park ticket (fund) or local epoch (run/recall).
// X0 is the grant size or scheduling slice in ticks.
.section .text.user, "ax"
.global parent, patron, rival, outsider, child, work, check_time
.macro invoke slot
    mov x1, #\slot
    svc #0
.endm
.macro allow slot
    invoke \slot
    cbz x0, bad
.endm
.macro deny slot
    invoke \slot
    cbnz x0, bad
.endm
.macro inspect
    invoke 5
    mov x9, #200
    udiv x19, x0, x9           // 5 ms
.endm
parent:
    inspect
    mov x2, x1                 // first park ticket
#if TEST == 2
    mov x0, x19
#else
    lsl x0, x19, #3            // 40 ms from A
#endif
    allow 1
    cmp x1, #1
    b.ne bad
    mov x2, x1
    mov x0, x19
    allow 2
first_stop:
    cbnz x1, bad               // interrupted, never finished
    allow 3
    cmp x1, #2                 // second park ticket
    b.ne bad
    deny 3                     // duplicate refund
    mov x0, x19
    deny 2                     // cannot run while unfunded
    invoke 4
parent_replay:
    mov x2, #1                 // B also issued epoch 1
    deny 3                     // A cannot recall B's grant
    mov x0, x19
    deny 2                     // nor run on B's time
    mov x2, #2
    mov x0, x19
    deny 1                     // nor replace the active sponsor
    invoke 4
    b bad

outsider:
    inspect
    mov x2, x1
    mov x0, x19
    deny 1                     // money and the current ticket, no target right
    invoke 4
    b bad

patron:
    inspect
    cmp x1, #2
    b.ne bad
    mov x2, #1
    mov x0, x19
    deny 1                     // stale park ticket
    mov x2, #2
    mov x0, #-1
    deny 1                     // overdraw
#if TEST == 2
    mov x0, x19
#else
    lsl x0, x19, #3            // B funds the original child
#endif
    allow 1
    cmp x1, #1                 // equal epoch numbers, distinct issuers
    b.ne bad
    mov x20, x1
    invoke 4
patron_run:
    mov x2, x20
#if TEST == 0
    lsl x0, x19, #3
#else
    mov x0, x19
#endif
    allow 2
second_stop:
#if TEST == 0
    cmp x1, #1
    b.ne bad
#else
    cbnz x1, bad
#endif
    allow 3
    deny 3
    invoke 4
    b bad

rival:
    inspect
    mov x2, #2
    mov x0, x19
    deny 1                     // lost the race for the same parked frame
    invoke 4
replay:
    mov x2, #2
    mov x0, x19
    deny 1                     // replay after another stop
#if TEST == 0
    mov x2, #3
    mov x0, x19
    deny 1                     // completed child cannot be restarted
#endif
    invoke 6
bad:
    brk #0
    b bad

// The child makes no syscall until completion and never asks who funded it.
// All of these registers belong to the computation, including the IPC registers.
child:
    mov x0, #0x123
    mov x1, #0x456
    mov x2, #0x789
    mov x3, #0xabc
    mov x19, #0xced
    mov x30, #0xfed
    stp x19, x30, [sp, #-16]!
    mov x24, #0
#if TEST == 0
    mrs x9, cntfrq_el0
    mov x10, #50
    udiv x9, x9, x10
    mrs x11, cntvct_el0
    add x11, x11, x9           // finite workload until start + 20 ms
#else
    mov x11, #-1
#endif
work:
    add x24, x24, #1
    mrs x10, cntvct_el0
check_time:
    cmp x10, x11
    b.lo work
    ldp x12, x13, [sp]
    cmp x12, x19
    b.ne bad
    cmp x13, x30
    b.ne bad
    cmp x0, #0x123
    b.ne bad
    cmp x1, #0x456
    b.ne bad
    cmp x2, #0x789
    b.ne bad
    cmp x3, #0xabc
    b.ne bad
    mov x0, #0xcafe
    svc #0
    b bad
