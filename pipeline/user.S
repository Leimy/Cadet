// Reuse the seven-frame boot ABI in mux/entry.S. Callback is a second
// client thread. The unused cleaner frame points at the failure trap.
.section .text.user, "ax"
.global client_a, client_b, mux, worker_a, worker_b, cleaner, callback
.global busy, cleanup_busy
.equ iterations, 0x2000000
.macro invoke op, slot
    mov x8, #\op
    mov x2, #\slot
    svc #0
.endm

client_a:
    mov x0, #0xcade
    str x0, [sp, #-16]!
    mov x3, #TEST
    invoke 1, 1
received:
    invoke 8, 0                  // immediate acknowledgement for timing
cleaner:
    brk #0
    b cleaner

// Add a unique bit at each stage. Keep ticket x1 unchanged across the chain.
.macro stage n, bit
    add x0, x0, #\bit
    mov x20, #\n
    b route
.endm
mux:
    stage 1, 1
client_b:                         // compiler
    stage 2, 2
worker_a:                         // optimizer
    stage 3, 4
worker_b:                         // code generator
    stage 4, 8
route:
    cmp x1, #1
    b.ne cleaner
    cmp x20, #DEPTH
    b.eq begin_work
    invoke 3, 1                  // tail call with the same donated grant
    b cleaner
begin_work:
    mov x19, x0
    mov x24, #iterations
busy:
    add x0, x0, x24
    subs x24, x24, #1
cleanup_busy:
    b.ne busy
    invoke 2, 0
late_refused:
    cbnz x0, cleaner
    cbnz x1, cleaner
    invoke 8, 0
    b cleaner

callback:
    mov x19, x1
    add x1, x19, #1
    invoke 5, 2                  // wrong generation
wrong_generation:
    cbnz x0, cleaner
    cbnz x1, cleaner
    mov x1, x19
    invoke 5, 1                  // wrong slot
wrong_slot:
    cbnz x0, cleaner
    cbnz x1, cleaner
    mov x1, x19
    invoke 5, 2                  // cancel the call from the client's domain
cancel_return:
    b cleaner
