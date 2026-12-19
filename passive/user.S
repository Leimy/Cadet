// Each client offers its own scheduling-context selector. The first
// invalid call tests a valid endpoint paired with an ungranted selector.
.section .text.user, "ax"
.global client_a, client_b, mux, worker_a, worker_b, cleaner, callback
.global busy, cleanup_busy
client_a:
    mov x20, #0
    b client
client_b:
    mov x20, #1
client:
    mov x8, #1
    mov x1, #1
    mov x2, #3
    sub x2, x2, x20
    svc #0
bad_funding:
    cbnz x0, failed_user
    mov x19, #0
    mov x21, #ROUNDS
again:
    add x19, x19, #1
    add x22, x20, x19, lsl #1
    add x0, x22, #17
    mov x1, #1
    add x2, x20, #2
    mov x8, #1
    svc #0
received:
    cmp x1, x22
    b.ne failed_user
#if ROUNDS == 1
#if SWAP
    cbz x20, check_answer         // A replied before B ran dry
    mov x9, #1
#else
    add x9, x20, #1              // A expired, B returned busy
#endif
    cmp x3, x9
    b.ne failed_user
    cbnz x0, failed_user
    b done
#endif
check_answer:
    cbnz x3, failed_user
    sub x9, x2, #1
    lsr x9, x9, #1
    add x9, x9, #1
    cmp x9, x19
    b.ne failed_user
    mov x9, #1024
#if SWAP
    eor x10, x20, #1
#else
    mov x10, x20
#endif
    lsl x9, x9, x10
    add x10, x9, #1
    mul x9, x9, x10
    add x10, x22, #17
    add x10, x10, x9, lsr #1
    cmp x0, x10
    b.ne failed_user
    cmp x19, x21
    b.lo again
done:
    mov x0, x19
    mov x8, #8
    svc #0
    // Hold all EL1-referenced labels fixed across workloads.
    .org 0x100
worker_a:
worker_b:
cleaner:
callback:
failed_user:
    brk #0
    b failed_user

// One passive actor. Initialize once, then resume its receive continuation
// on whichever CPU is supplying the next accepted scheduling context.
mux:
    mov x19, #0
    str x19, [sp, #-16]!
serve:
    ldr x9, [sp]
    cmp x9, x19
    b.ne failed_user
    add x19, x19, #1
    str x19, [sp]
    bic x9, x1, #1
    sub x9, x9, #2
    add x9, x9, x2
    cmp x9, x19
    b.ne failed_user
    and x10, x1, #1
#if ROUNDS == 1
#if SWAP
    cbnz x10, busy
#else
    b busy
#endif
#endif
#if SWAP
    eor x10, x10, #1
#endif
    mov x9, #1024
    lsl x9, x9, x10
sum:
    add x0, x0, x9
    subs x9, x9, #1
    b.ne sum
    b cleanup_busy
    .org 0x180
busy:
    add x0, x0, #1
    b busy
    .org 0x1a0
cleanup_busy:
    mov x2, x19
    mov x8, #2
    svc #0
receive_next:
    b serve
