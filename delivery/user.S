// The compiler and mux use the same summation loop. X20 remains the
// original compiler result throughout the mux's return computation.
.section .text.user, "ax"
.global client, mux, compiler, patron, agent, work, loop_test
.equ compile_count, 0x3000000
.equ return_count,  0x8000000
.macro invoke op, key
    mov x8, #\op
    mov x1, #\key
    svc #0
.endm
.macro add_sum count
    mov x9, #\count
    add x10, x9, #1
    mul x9, x9, x10
    add x11, x11, x9, lsr #1
.endm

client:
    mov x19, #0xcade
    str x19, [sp, #-16]!
    mov x0, x19
    mov x2, #1                    // spend all 5 ms of initial compiler time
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
    add x11, x19, #17
    add_sum compile_count
    add_sum return_count
    mvn x11, x11
    cmp x0, x11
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
    str x19, [sp, #-16]!
    add x0, x0, #17
    invoke 1, 1
mux_received:
    cmp x1, #3
    b.ne bad
    mov x20, x0
    str x20, [sp, #8]
    mov x24, #return_count
    bl work
mux_finished:
    ldp x9, x10, [sp]
    cmp x9, x19
    b.ne bad
    cmp x10, x20
    b.ne bad
    mvn x21, x0
    invoke 2, 3                   // try to replay the consumed inner ticket
inner_refused:
    cbnz x1, bad
    mov x0, x21
    mov x8, #2
    mov x1, x19
    svc #0
    b bad

compiler:
    cmp x1, #3
    b.ne bad
    mov x24, #compile_count
    bl work
compiled:
    mov x8, #2
    svc #0
    b bad

work:
    add x0, x0, x24
    subs x24, x24, #1
loop_test:
    b.ne work
    ret

// B funds the compiler, as in the earlier relay probe.
patron:
    mov x0, #0xbad
    invoke 2, 3
patron_refused:
    cbnz x1, bad
    mrs x19, cntfrq_el0
    mov x0, x19
    mov x2, #2
    invoke 3, 1
patron_ready:
    cbz x0, bad
    mov x2, x1
    mov x0, x19
    invoke 6, 2
    b bad

// C holds a mux-specific funding right and a distinct client cancellation
// right. C never receives the compiler's payload.
agent:
    invoke 4, 0                   // let B start the compiler
mux_parked:
    mov x19, x0                   // current park generation
    cmp x19, #1
    b.ne bad
    mov x0, #0xbad
    invoke 2, 2                   // cannot deliver a forged outer reply
forge_refused:
    cbnz x0, bad
    mov x2, #3
    invoke 5, 2                   // cannot cancel with the inner ticket
cancel_refused:
    cbnz x0, bad
    mrs x21, cntfrq_el0
    mov x0, x21
    mov x2, x19
    invoke 9, 2                   // cancellation slot cannot fund the mux
slot_refused:
    cbnz x0, bad
    mov x0, #-1
    invoke 9, 3                   // reject an overdraw
amount_refused:
    cbnz x0, bad
#if TEST == 1 || TEST == 3
    mov x10, #40
    udiv x9, x21, x10
    mrs x10, cntvct_el0
    add x9, x9, x10
delay:
    mrs x10, cntvct_el0
    cmp x10, x9
    b.lo delay
#endif
#if TEST == 3
    mov x2, #2
    invoke 5, 2                   // deadline policy: cancel with zero mux ticks
    b bad
#else
#if TEST == 2
    mov x10, #200
    udiv x0, x21, x10             // only 5 ms, force another stop
    mov x2, x19
    invoke 9, 3
parked_again:
    cmp x0, #2
    b.ne bad
    mov x20, x0
    mov x2, x19
    lsr x0, x21, #1
    invoke 9, 3                   // stale funding offer for the prior stop
stale_refused:
    cbnz x0, bad
    mov x19, x20
#endif
    mov x2, x19
    lsr x0, x21, #1               // lend up to 500 ms, refund unused ticks
    invoke 9, 3
    b bad
#endif
