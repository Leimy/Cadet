// One controller, four distinct worker address spaces. Only the controller
// interprets votes. It can change its threshold without changing EL1.
.section .text.user, "ax"
.global client_a, client_b, mux, worker_a, worker_b, cleaner, callback
.global busy, cleanup_busy, remote_run, remote_loop
.macro invoke op, slot
    mov x8, #\op
    mov x1, #1
    mov x2, #\slot
    svc #0
.endm

client_a:
    mov x19, #0                    // votes for 37
    mov x20, #0                    // votes for 42
    mov x21, #0                    // returned worker identities
    mov x22, #1
    mov x23, #0                    // no agreement
    mov x3, #48000                 // preempt W4 during its first local slice
#if REMOTE
    invoke 4, 4
#else
    invoke 1, 4
#endif
started:
    cmp x3, #(2 + REMOTE)
    b.ne cleaner
ask:
    mov x8, #1
    mov x1, #1
    mov x2, x22
    mov x3, #0
    svc #0
vote:
    cmp x3, #1
    b.ne cleaner
    cmp x1, #1
    b.ne cleaner
    cmp x2, x22
    b.ne cleaner
    mov x9, #1
    lsl x9, x9, x2
    tst x21, x9
    b.ne cleaner
    orr x21, x21, x9
    cmp x0, #37
    b.ne no
    add x19, x19, #1
    cmp x19, #TARGET
    b.eq agree
    b more
no:
    cmp x0, #42
    b.ne cleaner
    add x20, x20, #1
    cmp x20, #TARGET
    b.eq agree
more:
    add x22, x22, #1
    cmp x22, #4
    b.ls ask
    b decide
agree:
    mov x23, x0
decide:
    invoke 1, 1                    // cannot run a worker that has replied
duplicate_refused:
    cbnz x3, cleaner
    invoke 5, 1                    // a worker selector cannot revoke
slot_refused:
    cbnz x0, cleaner
    mov x1, #2                     // wrong generation
    mov x2, #5
    svc #0
epoch_refused:
    cbnz x0, cleaner
    invoke 5, 5
closed:
    cmp x0, #1
    b.ne cleaner
#if REMOTE
    cbz x1, cleaner                // remote credit still held
#else
    cbnz x1, cleaner
#endif
    lsr x0, x21, #1
    mov x1, x23
    mov x8, #8
    svc #0
cleaner:
callback:
    brk #0
    b cleaner

.macro worker n, count
    mov x24, #\count
    mov x19, #\n
    b busy
.endm
client_b:
    worker 0, 0x10000
mux:
    worker 1, 0x10000
worker_a:
    worker 2, 0x10000
worker_b:
    worker 3, 0x1000000
busy:
    add x0, x0, x24
    subs x24, x24, #1
cleanup_busy:
    b.ne busy
    mov x9, #VOTES
    lsr x9, x9, x19
    mov x0, #37
    mov x10, #42
    tst x9, #1
    csel x0, x0, x10, ne
    mov x8, #2
    svc #0
    b cleaner

// An uncooperative W4 for the SMP test. It never polls a cancel flag.
remote_run:
    mov x0, #0
    svc #0
remote_loop:
    add x0, x0, #1
    b remote_loop
