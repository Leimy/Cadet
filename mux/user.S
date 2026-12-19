// One persistent mux. A and B are outstanding at the same time.
// x8 operation, x0 payload, x1 slot or ticket, x2 cleanup order, x3 forward slot.
.section .text.user, "ax"
.global client_a, client_b, callback, mux, worker_a, worker_b, cleaner, busy, cleanup_busy
.macro expect reg, value
    cmp \reg, #\value
    b.ne bad
.endm
.macro invoke op, ticket
    mov x8, #\op
    mov x1, #\ticket
    svc #0
.endm

client_a:
    mov x0, #0x111
#if TEST >= 3
    mov x2, #2                  // schedule B before cleanup
#else
    mov x2, #1
#endif
    invoke 1, 1
#if TEST == 0
    expect x1, 2
    mvn x0, x0
    expect x0, 0x111
#else
    expect x1, 0
    expect x0, 1
#endif
    invoke 4, 0
    b bad

callback:
    expect x1, 2
    mov x0, #2
    invoke 6, 4                 // A has cancel authority, but B owns 4
    expect x1, 0
    mov x0, #1
    invoke 6, 2                 // call-only capability
    expect x1, 0
    mov x0, #2
    invoke 6, 2
    b bad

client_b:
    mov x0, #0x222
    invoke 1, 1
    expect x1, 4
    mvn x0, x0
    expect x0, 0x222
    invoke 4, 0
    b bad

mux:
    mov x19, #0xabc
    stp x0, x1, [sp, #-32]!
    invoke 3, 2                 // leave A pending, accept B
    stp x0, x1, [sp, #16]
    ldp x0, x1, [sp]
    expect x1, 2
    mov x3, #1
    invoke 1, 2                 // work on A
#if TEST == 0
    expect x1, 3
    stp xzr, xzr, [sp]
    invoke 2, 2
    expect x1, 4
#else
    expect x0, 1
    expect x1, 0
#endif
    expect x19, 0xabc
    ldp x9, x10, [sp]
#if TEST >= 2
    expect x9, 0x111            // pending or quarantined slot is still dirty
    expect x10, 2
#else
    cbnz x9, bad
    cbnz x10, bad
#endif
    ldp x0, x1, [sp, #16]
    expect x0, 0x222
    expect x1, 4
    mov x3, #1
    invoke 1, 4                 // work on B
    expect x1, 5
    mov x20, x0
    invoke 2, 2                 // stale A outer reply
    expect x1, 0
    mov x0, x20
    invoke 2, 4
    b bad

worker_a:
    expect x1, 3
    expect x0, 0x111
#if TEST == 0
    mvn x0, x0
    invoke 2, 3
    b bad
#endif
busy:
    add x24, x24, #1
    b busy

// Fresh stack in the mux domain. Clean only A's record.
cleaner:
    expect x1, 2
    adr x10, mux_top
    ldp x11, x12, [x10, #-32]
    expect x12, 2
    expect x11, 0x111
#if TEST == 1 || TEST == 3
    stp xzr, xzr, [x10, #-32]
    ldp x11, x12, [x10, #-32]
    cbnz x11, bad
    cbnz x12, bad
    invoke 5, 2
    b bad
#endif
cleanup_busy:
    add x24, x24, #1
    b cleanup_busy

worker_b:
    expect x1, 5
    expect x0, 0x222
    mvn x19, x0
    invoke 2, 3                 // stale A ticket cannot complete B
    expect x1, 0
    mov x0, x19
    invoke 2, 5
bad:
    brk #0
