#include "four-boot.inc"
    cmp x27, #10
    b.eq unmask_notice
    adr x9, active_epoch
    stlr xzr, [x9]                   // between dispatches
    msr cntv_ctl_el0, xzr
    isb
    cmp x27, #6
    b.eq milestone
    cmp x25, x20
    b.ne returned
    cmp x27, #1
    b.eq snapshot
    cmp x27, #2
    b.eq choose
    cmp x27, #8
    b.eq terminal
    cmp x27, #9
    b.eq mask_notice
    b failed

// Test controls. The scheduler delays SGI delivery, and a milestone
// inside the second handler releases it without ending that slice.
mask_notice:
    mov x9, #0x80
    msr icc_pmr_el1, x9
    isb
    b policy
unmask_notice:
    add x9, x20, #COMPILER
    cmp x25, x9
    b.ne failed
    ldr x9, [x23, #OWNER]
    cmp x9, #2
    b.ne failed
    adr x10, epochs
    str x24, [x10, #72]
    ldr x11, [x25, #72]
    str x11, [x10, #120]
    mov x9, #255
    msr icc_pmr_el1, x9
    isb
    b restore_frame

// Remote callers run a different EL0 continuation while blocked.
remote:
    cmp x25, x21
    b.ne poll_side
    cmp x27, #4
    b.ne 1f
    adr x9, gate
    ldar x10, [x9]
    str x10, [x21]
    b caller
1:  cmp x27, #8
    b.eq verified
    cmp x27, #1
    b.ne failed
    ldr x9, [x22, #STATE]
    cbnz x9, failed
    ldr x9, [x21, #8]
    cmp x9, #1
    b.ne denied
    mov x0, x22
    mov x1, x19
    ldr x2, [x21, #16]
    mrs x3, cntfrq_el0
    lsr x3, x3, #2                  // 250 ms per call
    bl offer
    cbz x0, denied
    ldr x9, [x21]
    str x9, [x22, #MSG]
    str x24, [x22, #POSTED]
    add x9, x22, #STATE
    mov x10, #1
    stlr x10, [x9]
    b side
denied:
    str xzr, [x21]
    b caller
poll_side:
    add x9, x21, #(5*FRAME)
    cmp x9, x25
    b.ne failed
    cmp x27, #7
    b.eq cancel_wait
    cmp x27, #5
    b.ne failed
    add x9, x22, #STATE
    ldar x10, [x9]
    cmp x10, #2
    b.ne poll_again
    ldr x10, [x25]
    str x10, [x22, #BATCHES]
    ldr x10, [x22, #MSG]
    ldr x11, [x22, #CANCELED]
    stp x10, x11, [x21]
    b caller
poll_again:
    adr x9, events
    ldar x10, [x9]                   // test gate only
    stp x10, x19, [x25, #8]
    b side

// Selector 5 belongs to the local cancellation continuation. The one-shot
// ticket in this guest is 1. No read of the loan until this CPU wins.
cancel_wait:
    cmp x19, #3
    b.ne cancel_denied
    ldp x9, x10, [x25, #8]
    cmp x9, #5
    b.ne cancel_denied
    cmp x10, #1
    b.ne cancel_denied
    add x9, x22, #STATE
    // Capture the target before claiming the slot. A subsequent change
    // of dispatch must never retarget this notification to a new call.
    adr x10, active_epoch
    ldar x28, [x10]
    mov x11, #WITHDRAWING
1:  ldaxr x10, [x9]
    cmp x10, #QUEUED
    b.ne cancel_denied
    stlxr w12, x11, [x9]
    cbnz w12, 1b
    adr x27, events
    isb
    mrs x10, cntvct_el0
    stp x24, x10, [x27, #8]          // cancel trap, withdrawal committed
    adr x9, mailbox
    stlr x28, [x9]                    // one source and one outstanding notice
    dsb ishst
    mov x9, #1                       // SGI 1 to CPU 0
    movk x9, #0x100, lsl #16
    msr icc_sgi1r_el1, x9
    isb
    mov x0, x22
    mov x1, x19
    ldr x2, [x25, #16]
    bl withdraw
    cbz x0, failed
    str xzr, [x22, #MSG]
    str x0, [x22, #CANCELED]
    mrs x10, cntvct_el0
    str x10, [x22, #FINISH]
    add x9, x22, #STATE
    mov x10, #2
    stlr x10, [x9]
    str x0, [x25]
    b side
cancel_denied:
    clrex
    str xzr, [x25]
    b side
caller:
    mov x0, x21
    mov x1, x19
    b resume
side:
    add x0, x21, #(5*FRAME)
    mov x1, x19
    b resume
verified:
    add x9, x22, #STATE
    mov x10, #3
    stlr x10, [x9]
1:  wfe
    b 1b

// Snapshot exposes ready identities and dependency. A stale dispatch
// must still claim the queued slot before accessing its reservation.
snapshot:
    adr x9, slots
    mov x10, #1
    mov x11, #0
    mov x12, #0
1:  add x13, x9, #STATE
    ldar x14, [x13]
    cmp x14, #QUEUED
    ccmp x14, #BOUND, #4, ne
    csel x14, x10, xzr, eq
    orr x11, x11, x14
    add x13, x9, #ONLINE
    ldar x14, [x13]
    cmp x14, #0
    csel x14, x10, xzr, ne
    orr x12, x12, x14
    add x9, x9, #128
    lsl x10, x10, #1
    cmp x10, #8
    b.ne 1b
    ldr x13, [x23, #OWNER]
    stp x11, x13, [x20]
    str x12, [x20, #16]
    adr x9, events
    ldr x10, [x9, #24]
    cbz x10, policy
    ldr x10, [x9, #32]
    cbnz x10, policy
    ldr x10, [x20, #24]              // first EL0 scheduler timestamp after SGI
    stp x10, x11, [x9, #32]
    str x13, [x9, #48]
    b policy
choose:
    adr x9, epochs
    ldr x0, [x9]
    bl next_epoch
    cbz x0, failed                   // never wrap into a used epoch
    mov x28, x0
    ldr x9, [x20, #16]             // domain dispatch selector
    cmp x9, #1
    b.ne rejected
    ldr x27, [x20]
    cmp x27, #4
    b.eq run_other
    sub x9, x27, #1
    cmp x9, #2
    b.hi rejected
    adr x22, slots
    add x22, x22, x9, lsl #7
    add x9, x22, #STATE
    ldr x10, [x20, #8]
    cbz x10, rejected
    ldr x10, [x23, #OWNER]
    cbz x10, claim_wait
    cmp x10, x27
    b.ne rejected
    ldar x10, [x9]
    cmp x10, #BOUND
    b.ne failed
    b select_loan
claim_wait:
    mov x11, #BOUND
1:  ldaxr x10, [x9]
    cmp x10, #QUEUED
    b.ne rejected
    stlxr w12, x11, [x9]
    cbnz w12, 1b
select_loan:
    mov x0, x22
    add x1, x23, #OWNER
    ldr x2, [x20, #8]
    bl select_slice
    cbz x0, failed
    mov x14, x0
    add x0, x20, #COMPILER
    mov x1, #4
    ldr x9, [x22, #FIRST]
    cbnz x9, begin_slice            // interrupted frame stays intact
    ldr x9, [x22, #MSG]
    stp x9, x27, [x0]
    mrs x9, cntvct_el0
    str x9, [x22, #FIRST]
    b begin_slice
run_other:
    ldr x9, [x23, #OTHER_COST]
    cbnz x9, rejected
    add x0, x20, #OTHER
    mov x1, #5
    mrs x14, cntfrq_el0
    lsr x14, x14, #2               // separate one-shot reservation
begin_slice:
    adr x9, epochs
    str x28, [x9]
    adr x9, active_epoch
    stlr x28, [x9]
    ldr x9, [x23, #ORDER]
    add x9, x27, x9, lsl #4
    str x9, [x23, #ORDER]
    isb
    mrs x9, cntvct_el0
    str x9, [x23, #START]
    adr x10, timeline
    ldur x11, [x10, #-8]
    cmp x11, #6
    b.hs failed
    str x9, [x10, x11, lsl #3]
    add x11, x11, #1
    stur x11, [x10, #-8]
    cmp x11, #3
    b.ne 1f
    adr x10, events
    stlr x9, [x10]                   // fixture: third dispatch has begun
1:  msr cntv_tval_el0, x14
    mov x9, #1
    msr cntv_ctl_el0, x9
    isb
    cmp x27, #2
    b.ne resume
    adr x10, epochs
    ldr x9, [x10, #80]
    cbnz x9, resume
    mrs x9, cntv_cval_el0
    str x9, [x10, #80]               // first timer deadline of client 2
    b resume
rejected:
    clrex
    ldr x9, [x23, #REJECTS]
    add x9, x9, #1
    str x9, [x23, #REJECTS]
    str xzr, [x20]
    b policy

// Voluntary yield inside the build. Publish the test milestone only
// after actual work. Account for the prefix just like an interrupted slice.
milestone:
    add x0, x20, #COMPILER
    cmp x25, x0
    b.ne failed
    adr x10, gate
    stlr x24, [x10]
    mov x3, #0
    b charge

interrupt:
    cbnz x19, failed
    mrs x9, icc_iar1_el1
    cmp x9, #1
    b.eq notice                      // do not touch the live timer yet
    msr cntv_ctl_el0, xzr
    isb
    cmp x9, #27
    b.ne failed
    msr icc_eoir1_el1, x9
    adr x10, active_epoch
    stlr xzr, [x10]
    ldr x9, [x23, #IRQS]
    add x9, x9, #1
    str x9, [x23, #IRQS]
    cmp x9, #1
    b.ne second_cut
    str x24, [x23, #CUT]
    adr x10, events
    ldr x11, [x25, #72]
    str x11, [x10, #56]              // saved loop count at timer IRQ
    mov x3, #0
    b charge
second_cut:
    adr x10, epochs
    str x24, [x10, #104]
    mov x3, #0
    b charge
notice:
    msr icc_eoir1_el1, x9
    isb
    adr x10, mailbox
    ldar x0, [x10]
    stlr xzr, [x10]                  // consume this single-use notice
    adr x10, active_epoch
    ldar x1, [x10]
    adr x10, epochs
    stp x0, x1, [x10, #24]
    str x24, [x10, #40]
    bl applies
    cbz x0, stale
changed:
    msr cntv_ctl_el0, xzr
    isb
    adr x10, active_epoch
    stlr xzr, [x10]
    adr x10, events
    ldr x11, [x10, #24]
    cbnz x11, failed
    str x24, [x10, #24]
    ldr x11, [x25, #72]
    ldr x12, [x25, #256]
    adr x13, build_loop
    sub x12, x12, x13
    stp x11, x12, [x10, #64]
    mov x3, #0                        // same accounting as a timer stop
    b charge
stale:
    // Diagnostics only. No accounting transition, timer write, address
    // space switch or scheduler return. Restore the interrupted frame.
    adr x10, epochs
    ldr x11, [x23, #OWNER]
    ldr x12, [x25, #72]
    stp x11, x12, [x10, #48]
    ldr x11, [x25, #256]
    adr x12, build_loop
    sub x11, x11, x12
    str x11, [x10, #64]
    mrs x11, cntv_cval_el0
    mrs x12, cntv_ctl_el0
    stp x11, x12, [x10, #88]
    isb
    mrs x11, cntvct_el0
    str x11, [x10, #112]
    b restore_frame
returned:
    cmp x27, #3
    b.ne failed
    add x9, x20, #OTHER
    cmp x25, x9
    b.eq other_done
    ldr x3, [x25, #8]
    cbz x3, failed
charge:
    add x9, x20, #COMPILER
    cmp x25, x9
    b.ne failed
    ldr x9, [x23, #OWNER]
    sub x9, x9, #1
    cmp x9, #2
    b.hi failed
    adr x22, slots
    add x22, x22, x9, lsl #7
    mov x0, x22
    add x1, x23, #OWNER
    ldr x9, [x23, #START]
    sub x2, x24, x9
    bl stop_slice
    cmp x0, #1
    b.eq notify
    cmp x0, #2
    b.ne failed                     // exhausted or invalid fails this test
    ldr x9, [x25]
    str x9, [x22, #MSG]
    str x24, [x22, #FINISH]
    add x10, x22, #STATE
    stlr x0, [x10]
    b notify
other_done:
    ldr x9, [x23, #START]
    sub x9, x24, x9
    str x9, [x23, #OTHER_COST]
    mov x0, #2
notify:
    str x0, [x20]
#define REPORT_BASE timeline
#define REPORT_WORDS 6+9+3*16+10+16
#include "four-return.inc"

.section .data.port, "aw"
.balign 128
bank: .zero 9*FRAME
.balign 128
    .quad 0
timeline: .zero 48
gate: .quad 0
report: .zero 64
slots: .zero 3*128
events: .zero 10*8
epochs: .quad 0                      // CPU 0 dispatch counter
active_epoch: .quad 0                // published, zero between slices
mailbox: .quad 0                     // SGI is just the wakeup
    .zero 13*8                       // fixture observations
#include "four-stacks.inc"
