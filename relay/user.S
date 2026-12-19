// X8 = operation, X0 = payload or ticks, X1 = selector or reply ticket.
// X2 carries the requested initial grant, park ticket or generation.
.section .text.user, "ax"
.global client, mux, compiler, patron, agent, work, loop_test
.equ iterations, 0x3000000
.macro invoke op, key
    mov x8, #\op
    mov x1, #\key
    svc #0
.endm

client:
    mov x19, #0xcade
    str x19, [sp, #-16]!
    mov x0, x19
#if TEST == 2
    mov x2, #1                  // 5 ms, completely spent before handoff
#else
    mov x2, #8                  // 40 ms, recalled at first preemption
#endif
    invoke 1, 1
client_received:
    ldr x9, [sp]
    cmp x9, x19
    b.ne bad
#if TEST == 3
    cbnz x1, bad
    cmp x0, #1
    b.ne bad
#else
    cmp x1, #2
    b.ne bad
    // Independent check of the arithmetic, mux transformation and result.
    mov x9, #iterations
    add x10, x9, #1
    mul x9, x9, x10
    add x9, x19, x9, lsr #1
    add x9, x9, #17
    mvn x9, x9
    cmp x0, x9
    b.ne bad
#endif
    invoke 8, 0
bad:
    brk #0
    b bad

mux:
    cmp x1, #2
    b.ne bad
    mov x19, x1
    stp x0, x19, [sp, #-16]!
    add x0, x0, #17
    invoke 1, 1
mux_received:
    cmp x1, #3
    b.ne bad
    ldp x9, x10, [sp]
    cmp x10, x19
    b.ne bad
    mov x11, #0xcade
    cmp x9, x11
    b.ne bad
    mvn x20, x0
    invoke 2, 3                 // stale inner ticket cannot reply to client
mux_refused:
    cbnz x1, bad
    mov x0, x20
    mov x8, #2
    mov x1, x19
    svc #0
    b bad

compiler:
    cmp x1, #3
    b.ne bad
    stp x0, x1, [sp, #-16]!
    mov x19, x0
    mov x20, x1
    mov x24, #iterations
    // Fixed work. Time parked cannot advance this computation.
work:
    add x0, x0, x24
    subs x24, x24, #1
loop_test:
    b.ne work
    ldp x9, x10, [sp]
    cmp x9, x19
    b.ne bad
    cmp x10, x20
    b.ne bad
    cmp x1, x20
    b.ne bad
    mov x8, #2                  // still has the original inner ticket
    svc #0
    b bad

patron:
    mov x0, #0xbad
    invoke 2, 3                 // correct ticket, wrong actor
patron_refused:
    cbnz x1, bad
    mrs x19, cntfrq_el0
    mov x0, x19
    mov x2, #1                  // stale parking ticket
    invoke 3, 1
stale_refused:
    cbnz x0, bad
    mov x2, #2
    mov x0, x19
    invoke 3, 1                 // attach B's grant, let agent take a turn
patron_ready:
    cbz x0, bad
    mov x2, x1
    mov x0, x19
    invoke 6, 2                 // resume; B has no return edge
    b bad

agent:
    mov x2, #3
    invoke 5, 2                 // inner ticket cannot cancel the outer call
agent_refused:
    cbnz x0, bad
#if TEST == 1
    mrs x9, cntfrq_el0
    mov x10, #40
    udiv x9, x9, x10
    mrs x10, cntvct_el0
    add x9, x9, x10
delay:
    mrs x10, cntvct_el0
    cmp x10, x9
    b.lo delay
#endif
#if TEST == 3
    mov x2, #2
    invoke 5, 2                 // client-authorized cancellation
#else
    invoke 4, 0
#endif
    b bad
