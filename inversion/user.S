.section .text.user, "ax"
.global scheduler, client, spare, compiler, other, build_loop
// The first four words hold the test settings. All priorities and the choice of
// whether to propagate a waiter's priority live in the scheduling domain.
scheduler:
    mov x19, #INHERIT
    mov x20, #URGENT                 // bit per caller
    b configured
cancel_mode: .word CANCEL
configured:
    mrs x21, cntfrq_el0
    mov x26, #0                       // one optional timed slice for caller 2
    mov x22, #1                       // competing job ready after first slice
wait_online:
    mov x8, #1
    svc #0
    cmp x2, #7
    b.ne wait_online
    cmp x0, #1
    b.ne wait_online
    mov x0, #1
    mov x1, x21                      // initial slice ends at voluntary yield
    mov x2, #1
    mov x8, #2
    svc #0
    cmp x0, #1
    b.ne bad
    mov x0, #1
    mov x9, #1000
    udiv x1, x21, x9
    mov x2, #1
    mov x8, #2
    svc #0
cut:
    cmp x0, #1                       // timer returned the scheduling decision
    b.ne bad
arrivals:
    mov x8, #1
    svc #0
    cmp x1, #1
    b.ne bad
    cmp x0, #7
    b.ne arrivals                     // fixture barrier for comparable runs
    mov x0, #2                       // try to substitute a queued payer
    mov x1, x21
    mov x2, #1
    mov x8, #2
    svc #0
refused:
    cbnz x0, bad
    ldr w9, cancel_mode
    cmp w9, #2
    b.lo decide
    mov x8, #9                       // fixture: defer SGI delivery on CPU 0
    svc #0
decide:
    mrs x3, cntvct_el0              // scheduler running again
    mov x8, #1
    svc #0
    orr x9, x0, x22
    cbz x9, complete
    // x0 ready mask incl. holder, x1 active caller (zero at receive).
    // x23 best runnable identity, x24 best rank, x25 effective server rank.
    mov x23, #4
    lsl x24, x22, #1                 // unrelated job has medium rank 2
    mov x25, #0
    mov x10, #1
    mov x11, #1
scan:
    tst x0, x11
    b.eq advance
    mov x12, #1
    tst x11, x20
    cinc x12, x12, ne
    cinc x12, x12, ne                // urgent rank 3, other callers rank 1
    cbz x1, eligible
    cbnz x19, donate
    cmp x10, x1
    b.ne advance
donate:
    cmp x12, x25
    csel x25, x12, x25, hi
    b advance
eligible:
    cmp x12, x24
    csel x23, x10, x23, hi
    csel x24, x12, x24, hi
advance:
    lsl x11, x11, #1
    add x10, x10, #1
    cmp x10, #4
    b.ne scan
    cmp x25, x24
    csel x23, x1, x23, hi            // only the current holder can resume
    mov x0, x23
    mov x1, x21                      // longer than every remaining grant
    cmp x23, #2
    b.ne dispatch_job
    ldr w9, cancel_mode
    cmp w9, #3
    b.ne dispatch_job
    cbnz x26, dispatch_job
    mov x26, #1
    mov x9, #1000
    udiv x1, x21, x9                 // require a genuine timer IRQ after stale SGI
dispatch_job:
    mov x2, #1
    mov x8, #2
    svc #0
reconsider:
    cmp x0, #1
    b.eq decide                      // preempted, refresh dependencies
    cmp x0, #2
    b.ne bad
    cmp x23, #4
    csel x22, xzr, x22, eq
    b decide
complete:
    mov x8, #8
    svc #0
bad:
    brk #0
    b bad

client:
    mov x19, x0
    cmp x19, #1
    b.eq send
1:  mov x10, #1024
2:  subs x10, x10, #1
    b.ne 2b
    mov x8, #4
    svc #0
    cbz x0, 1b
send:
    mov x1, #1
    mov x2, #0
    mov x8, #1
    svc #0
    cbnz x0, bad
    add x0, x19, #17
    mov x1, #1
    add x2, x19, #1
    mov x8, #1
    svc #0
received:
    ldr w9, cancel_mode
    cbz w9, answered
    cmp x19, #3
    b.ne answered
    cbnz x0, bad
    cmp x1, #1                       // cancellation, no compiler result
    b.ne bad
    b verified_reply
answered:
    cbnz x1, bad
    mov x9, #1024
    mov x10, #0x800000
    ldr w11, cancel_mode
    cmp w11, #2
    ccmp x19, #1, #4, lo             // two long jobs in delayed cases
    csel x9, x10, x9, eq
    add x10, x9, #1
    mul x9, x9, x10
    add x10, x19, #17
    add x10, x10, x9, lsr #1
    cmp x0, x10
    b.ne bad
verified_reply:
    mov x8, #8
    svc #0

// Different saved frame in each caller's runtime. Check arithmetic in
// batches before yielding so the original caller can receive its reply.
spare:
    mov x0, #0
1:  mov x9, #4096
    mov x10, #0
2:  add x10, x10, x9
    subs x9, x9, #1
    b.ne 2b
    mov x11, #0x800000
    add x11, x11, #2048
    cmp x10, x11
    b.ne bad
    add x0, x0, #1
poll:
    mov x8, #5
    svc #0
    ldr w9, cancel_mode
    cbz w9, 1b
    cmp x2, #3
    b.ne 1b
    cbz x1, 1b
    // The test gate marks the third dispatch. Give the interrupted
    // compiler time to execute more instructions before withdrawing.
    mrs x9, cntfrq_el0
    add x9, x1, x9, lsr #14
3:  mrs x10, cntvct_el0
    cmp x10, x9
    b.lo 3b
    mov x12, x0
    mov x8, #7
    mov x1, #4                       // funding is not cancellation authority
    mov x2, #1
    svc #0
    cbnz x0, bad
    mov x1, #5
    mov x2, #2                       // wrong ticket
    svc #0
    cbnz x0, bad
    mov x2, #1
    svc #0
withdrawn:
    cmp x0, #1
    b.ne bad
    svc #0                           // duplicate cannot refund or interrupt
    cbnz x0, bad
    mov x0, x12
    b poll

compiler:
    mov x19, #0
    str x19, [sp, #-16]!
serve:
    ldr x9, [sp]
    cmp x9, x19
    b.ne bad
    add x19, x19, #1
    str x19, [sp]
    mov x9, #1024
    mov x10, #0x800000
    cmp x1, #1
    csel x9, x10, x9, eq
    b.eq build_prefix
    ldr w11, cancel_mode
    cmp w11, #2
    b.lo build_loop
    mov x9, x10
    mov x11, #256
    b prefix
build_prefix:
    mov x11, #4096
prefix:
    add x0, x0, x9
    sub x9, x9, #1
    subs x11, x11, #1
    b.ne prefix
    mov x8, #6                       // yield and release senders mid-build
    mov x11, #10                     // fixture: unmask after 256 terms for caller 2
    cmp x1, #1
    csel x8, x8, x11, eq
    svc #0
build_loop:
    add x0, x0, x9
    subs x9, x9, #1
    b.ne build_loop
    mov x8, #3
    svc #0
receive_next:
    b serve

other:
    mrs x9, cntfrq_el0
    mov x10, #125
    udiv x9, x9, x10                 // 8 ms of competing EL0 work
    mrs x10, cntvct_el0
    add x9, x9, x10
1:  mrs x10, cntvct_el0
    cmp x10, x9
    b.lo 1b
    mov x8, #3
    svc #0
    b bad
