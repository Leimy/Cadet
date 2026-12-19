// EL0 supervisor doubles as the synchronous caller after activation.
.section .text.user, "ax"
.global client_a, client_b, mux, worker_a, worker_b, cleaner, callback
.global busy, cleanup_busy, service
.macro activate selector
    mov x8, #7
    mov x1, #\selector
    svc #0
.endm
client_a:
    activate 1                     // call-only selector
bad_slot:
    cbnz x0, failed_user
    activate 3
activated:
    cmp x0, #1
    b.ne failed_user
    activate 3                     // consumed
duplicate_denied:
    cbnz x0, failed_user
    mov x19, #0
    mov x20, #ROUNDS
again:
    add x19, x19, #1
    mov x0, #0xcade
    add x0, x0, x19
    mov x1, #1
    mov x8, #1
    svc #0
received:
    cmp x1, x19
    b.ne failed_user
    cmp x2, #1
    b.ne got_reply
    cbnz x0, failed_user           // canceled calls cannot leak a value
    b next
got_reply:
    cmp x2, #2
    b.ne failed_user
    mov x9, #0xcade
    add x9, x9, x19
    eor x9, x9, x19
    add x9, x9, #17
    cmp x0, x9
    b.ne failed_user
next:
    cmp x19, x20
    b.lo again
    mov x0, x19
    mov x8, #8
    svc #0
client_b:
mux:
worker_a:
worker_b:
cleaner:
busy:
cleanup_busy:
failed_user:
    brk #0
    b failed_user

// Separate client-domain continuation with the right to cancel.
callback:
    mov x8, #5
    mov x2, #2
    svc #0
cancel_again:
    b callback

// The initial PC is used once. All later calls resume at the return
// from reply-and-receive with the original stack and saved registers.
service:
    mov x19, #0
    str x19, [sp, #-16]!
serve:
    ldr x9, [sp]
    cmp x9, x19
    b.ne failed_user
    add x19, x19, #1
    cmp x19, x1
    b.ne failed_user
    str x19, [sp]
    eor x0, x0, x1
    add x0, x0, #17
    mov x8, #2
    svc #0
receive_next:
    b serve
