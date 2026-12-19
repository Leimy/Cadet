// Seven-frame boot ABI. A client, four workers and a client callback.
// The cleaner frame is unused.
.section .text.user, "ax"
.global client_a, client_b, mux, worker_a, worker_b, cleaner, callback
.global busy, cleanup_busy
.macro invoke op, slot
    mov x8, #\op
    mov x2, #\slot
    svc #0
.endm
client_a:
    mov x0, #0xcade
    mov x3, #WIDTH
    mov x4, #TEST
    mov x5, #COMPLETED
    invoke 1, 1
received:
    cbnz x0, acknowledge
    // All four results arrived. Combine in worker order in EL0.
    add x0, x2, x3, lsl #1
    add x0, x0, x4, lsl #2
    add x0, x0, x5, lsl #3
acknowledge:
    mov x8, #8
    svc #0
cleaner:
    brk #0
    b cleaner

client_b:
    b start_worker
mux:
    b start_worker
worker_a:
    b start_worker
worker_b:
    b start_worker
start_worker:
    cmp x1, #1
    b.ne cleaner
    mov x19, x2
    mul x0, x0, x19
    stp x0, x1, [sp, #-16]!
    invoke 4, 0
resume_worker:
    ldp x9, x10, [sp]
    cmp x9, x0
    b.ne cleaner
    cmp x10, x1
    b.ne cleaner
    mov x24, #0x10000
    mov x9, #0x2000000
    cmp x19, #(WIDTH - COMPLETED)
    csel x24, x9, x24, eq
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
    invoke 5, 2
wrong_generation:
    cbnz x0, cleaner
    cbnz x1, cleaner
    mov x1, x19
    invoke 5, 1
wrong_slot:
    cbnz x0, cleaner
    cbnz x1, cleaner
    mov x1, x19
    invoke 5, 2
cancel_return:
    cbnz x0, cleaner
    cbnz x1, cleaner
    invoke 8, 0
    b cleaner
