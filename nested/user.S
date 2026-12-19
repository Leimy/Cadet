// EL0 test actors. The mux forwards one call, the compiler complements a word.
.section .text.user, "ax"
.global client, mux, compiler, rounds, received, mux_result, mux_next, compiler_next
.type client, %function
client:
    mov x19, #0xc1
    str x19, [sp, #-16]!
    mov x8, #1
    mov x2, #0
    ldr x20, rounds
    mov x22, #0
#ifdef TIMER_TEST
    mov x0, #0xdead
    mov x1, #1
#ifdef MANUAL
    mov x2, #2                   // ask for a client callback at the timer event
#else
    mov x2, #1                   // request cancellation on timeout
#endif
    svc #0
.global canceled
canceled:
    cbnz x1, bad
    cmp x0, x2
    b.ne bad
    mov x2, #0
    mov x22, #2
    sub x20, x20, #1
#endif
    ldr x21, =0x7ff800000000cafe
again:
    mov x0, x21
    mov x1, #1
    add x22, x22, #2
    svc #0
received:
    cmp x1, x22
    b.ne bad
    mvn x3, x21
    cmp x0, x3
    b.ne bad
    ldr x4, [sp]
    cmp x4, #0xc1
    b.ne bad
    add x21, x21, #1
    subs x20, x20, #1
    b.ne again
    mov x0, #0xcafe
    svc #1
bad:
    brk #0
    b bad
.size client, .-client

.type mux, %function
mux:
    mov x19, #0x51
    str x19, [sp, #-16]!
mux_work:
    mov x20, x1                  // retain the outer ticket while blocked
    mov x8, #1
    mov x1, #1
    svc #0
mux_result:
    add x3, x20, #1
    cmp x1, x3
    b.ne bad
    mov x8, #2
#ifdef TIMER_TEST
    mov x21, x0
    mov x1, #2                   // canceled outer ticket
    svc #0
.global outer_rejected
outer_rejected:
    cbnz x1, bad
    mov x0, x21
#endif
    mov x1, x20
    svc #0
mux_next:
    ldr x3, [sp]
    cmp x3, #0x51
    b.ne bad
    b mux_work
.size mux, .-mux

.type compiler, %function
compiler:
    mov x19, #0x52
    str x19, [sp, #-16]!
    mov x8, #2
#ifdef TIMER_TEST
    cmp x1, #3
    b.ne fresh
.global busy, busy_end, inner_rejected
busy:
    add x24, x24, #1
    b busy
busy_end:
fresh:
    mov x20, x0
    mov x21, x1
    mov x1, #3                   // canceled inner ticket
    svc #0
inner_rejected:
    cbnz x1, bad
    mov x0, x20
    mov x1, x21
#endif
compile:
    mvn x0, x0
    svc #0
compiler_next:
    ldr x3, [sp]
    cmp x3, #0x52
    b.ne bad
    b compile
.size compiler, .-compiler
#ifdef MANUAL
.global cancel_handler, refused, stale_cancel
cancel_handler:
    mov x19, x0                  // interrupted call's outer ticket
    mov x8, #3
    mov x1, x19
    mov x2, #1                   // call authority cannot cancel
    svc #0
refused:
    cbnz x1, bad
    mov x2, #2
    add x1, x19, #2              // wrong ticket
    svc #0
stale_cancel:
    cbnz x1, bad
    mov x1, x19
    svc #0                       // success wakes original client directly
    b bad
#endif
.balign 8
rounds:
    .quad REPETITIONS
