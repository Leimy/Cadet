#include "deployment.h"
#include "entry.S"

// A prebound fault continuation for the dispatch endpoint. Both frames
// run at EL0. A single CPU owns the endpoint and the two separate grants.
// The dormant VM and the jobs each keep their own clocks and saved frames.
.global guarded_image
.equ guarded_image, 1
.section .text.guard, "ax"
.equ INITIAL, 0
.equ CREDIT, 8                      // two consecutive balances
.equ ENTRIES, 24                    // two entry counts
.equ GENERATION, 40                 // 0 primary, 1 successor, 2 stopped
.equ EXPIRES, 48                    // hardware timer IRQ count
.equ CUTOVER, 56
.equ NEXT_INITIAL, 64
.equ OLD_VIEW, 72
.equ COMPLETION, 80
.equ FINAL_VIEW, 88
.equ GROSS, 96                      // two elapsed totals, before clamping
.equ STARTED, 112
.equ LAST_ASID, 120

guard_resume:
    adr x9, guard
    ldr x10, [x9, #INITIAL]
    cbnz x10, 1f
    ldr x10, [x23]                  // both grants funded once at boot
    mov x11, #1000
    mov x12, #PRIMARY_MS
    mul x12, x12, x10
    udiv x12, x12, x11
    mov x13, #NEXT_MS
    mul x13, x13, x10
    udiv x13, x13, x11
    str x12, [x9, #INITIAL]
    str x13, [x9, #NEXT_INITIAL]
    stp x12, x13, [x9, #CREDIT]
1:  ldr x11, [x9, #GENERATION]
#ifdef EXTERNAL
    cmp x11, #2
    b.eq replacement_resume
#endif
    cmp x11, #1
    b.hi failed
    adr x12, tables+12*4096
    movk x12, #5, lsl #48
    cbz x11, 2f
    adr x12, recovery_tables
    movk x12, #7, lsl #48
2:  msr ttbr0_el1, x12
    isb
    add x13, x9, x11, lsl #3
resume_meter:
    ldr x12, [x13, #ENTRIES]
    add x12, x12, #1
    str x12, [x13, #ENTRIES]
    ldr x12, [x13, #CREDIT]
    cbz x12, failed
    mrs x14, cntvct_el0
    str x14, [x9, #STARTED]
    add x14, x14, x12
    msr cntv_cval_el0, x14
    mov x14, #1
    msr cntv_ctl_el0, x14
    isb
    mov x25, x20
    b restore_frame

// Debit on every SVC, before admitting the requested operation. Returning
// from a blocking call arms just the unspent ticks, even after a retry.
guard_debit:
    stp x29, x30, [sp, #-16]!
    adr x21, guard
    mrs x9, ttbr0_el1
    lsr x9, x9, #48
    str x9, [x21, #LAST_ASID]
    ldr x10, [x21, #GENERATION]
    add x22, x21, x10, lsl #3
#ifdef EXTERNAL
    adr x9, relief
    cmp x10, #2
    csel x22, x9, x22, eq
#endif
    ldr x0, [x22, #CREDIT]
    ldr x1, [x21, #STARTED]
    sub x1, x24, x1
    ldr x10, [x22, #GROSS]
    add x10, x10, x1
    str x10, [x22, #GROSS]
    bl residual
    str x0, [x22, #CREDIT]
    ldp x29, x30, [sp], #16
    ret

guard_timer:
    cmp x25, x20
    b.ne failed
    msr cntv_ctl_el0, xzr
    isb
    msr icc_eoir1_el1, x9
    isb
    bl guard_debit
    cbnz x0, guard_resume
    ldr x9, [x21, #EXPIRES]
    add x9, x9, #1
    str x9, [x21, #EXPIRES]

guard_exhausted:
    adr x9, view
    ldar x10, [x9]
    ldr x11, [x21, #GENERATION]
    add x11, x11, #1
    str x11, [x21, #GENERATION]
    cmp x11, #1
    b.ne no_successor
    str x24, [x21, #CUTOVER]
    str x10, [x21, #OLD_VIEW]
    ldr x12, [x23, #OTHER_COST]     // durable completion receipt for fixture
    str x12, [x21, #COMPLETION]

    // Retire the old continuation. Supply the receipt and a clean frame.
    // No change to the domain word, queued messages, jobs or caller grants.
    mov x9, x20
    mov x10, #(FRAME/16)
1:  stp xzr, xzr, [x9], #16
    subs x10, x10, #1
    b.ne 1b
    str x12, [x20]
    adr x9, recovery_top
    adr x10, NEXT_ENTRY
    stp x9, x10, [x20, #248]
    mov x9, #0x340
    str x9, [x20, #264]
    b guard_resume

no_successor:
    // Terminal probe. Report stopped state without waiting for blocked
    // clients to complete. The guest exits with the grant still held.
    str x10, [x21, #FINAL_VIEW]
#ifdef EXTERNAL
    cmp x11, #2
    b.eq publish_failure
#endif
    b print_report
