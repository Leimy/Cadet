// Same four CPU boot, mappings and saved frames as the inversion guest.
#include "../inversion/four-boot.inc"
    msr cntv_ctl_el0, xzr
    isb
    cmp x25, x20
    b.ne worker_trap
#ifdef GUARDED
    // Charge through trap entry before accepting any supervisor operation.
    bl guard_debit
    cbz x0, guard_exhausted
#endif
#ifdef POLICY_VM
    cmp x27, #12
    b.eq vm_call
    cmp x27, #14
    b.eq vm_report
#endif
    cmp x27, #1
    b.eq snapshot
    cmp x27, #2
    b.eq choose
    cmp x27, #8
    b.eq terminal
    cmp x27, #9
    b.eq configure_test
    cmp x27, #10
    b.eq inject
    b failed

// x1 op, x2 client/job, x3 observed version for commit. x0 returns
// installed proposal or zero, x1 the old state, x2 failed CAS count.
// The exclusive reservation does not span a function call.
update:
    stp x29, x30, [sp, #-80]!
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x20, x1
    mov x21, x2
    mov x22, x3
    adr x23, view
    mov x24, #0
propose:
    ldar x19, [x23]
    // MERGE fixture only. Both cancellation handlers must sample the
    // same word before either attempts the first conditional store.
    cmp x20, #2
    b.ne compute
    cbnz x24, compute
    and x9, x19, #7
    cmp x9, #7                       // duplicate attempts skip the barrier
    b.ne compute
    ldr x9, [x23, #8]
    cmp x9, #1
    b.ne compute
    add x9, x23, x21, lsl #3
    add x9, x9, #24                 // ready[2,3] at +40,+48
    stlr x19, [x9]
    eor x10, x21, #1
    add x9, x23, x10, lsl #3
    add x9, x9, #24
1:  ldar x10, [x9]
    cbz x10, 1b
    cmp x10, x19
    b.ne failed
compute:
    mov x0, x19
    mov x1, x20
    mov x2, x21
    mov x3, x22
    bl change_view
    cbz x0, result
install:
    ldaxr x9, [x23]
    cmp x9, x19
    b.ne conflict
    stlxr w10, x0, [x23]
    cbz w10, result
conflict:
    clrex
    add x24, x24, #1
    b propose
result:
    mov x1, x19
    mov x2, x24
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #80
    ret

remote:
    cmp x25, x21
    b.ne callback
#ifdef EXTERNAL
    cmp x27, #15
    b.hs sponsor_trap
#endif
    cmp x27, #8
    b.eq verified
    cmp x27, #4
    b.ne post
    adr x9, view+16
    ldar x10, [x9]
    str x10, [x21]
    b caller
post:
    cmp x27, #11
    b.ne failed
    ldr x9, [x22, #STATE]
    cbnz x9, failed
    ldr x9, [x21, #8]
    cmp x9, #1
    b.ne failed
    mov x0, x22
    mov x1, x19
    ldr x2, [x21, #16]
    mrs x3, cntfrq_el0
    lsr x3, x3, #2
    bl offer
    cbz x0, failed
    ldr x9, [x21]
    str x9, [x22, #MSG]
    str x24, [x22, #POSTED]
    mov x9, #1
    str x9, [x22, #STATE]
    // Reserve the bottom 2 KiB of this caller's page for its C sibling.
    add x9, x21, #(5*FRAME)
    ldr x10, [x9, #248]
    sub x10, x10, #2048
    str x10, [x9, #248]
    mov x1, #1
    mov x2, x19
    mov x3, xzr
    bl update
    cbz x0, failed
    b side
callback:
    add x9, x21, #(5*FRAME)
    cmp x25, x9
    b.ne failed
    cmp x27, #7
    b.eq cancel_wait
    cmp x27, #5
    b.ne failed
    add x9, x22, #STATE
    ldar x10, [x9]
    cmp x10, #2
    b.eq completed
    ldr x9, [x22, #BATCHES]
    add x9, x9, #1
    str x9, [x22, #BATCHES]
    // Test release times for both independent EL0 cancellation actors.
    cmp x19, #1
    b.eq no_trigger
    adr x9, view+32
    ldar x10, [x9]
    cbz x10, no_trigger
    mrs x11, cntvct_el0
    cmp x11, x10
    b.lo no_trigger
    cmp x19, #2
    b.eq triggered
    adr x9, view+24
    ldar x10, [x9]
    cbz x10, no_trigger
    adr x9, view
    ldr x10, [x9, #8]
    cmp x10, #9
    b.eq solo_poll
triggered:
    mov x10, #1
    str x10, [x25]
    b side
no_trigger:
    str xzr, [x25]
    b side

cancel_wait:
    cmp x19, #1
    b.eq no_trigger
    ldp x9, x10, [x25]
    cmp x9, #5
    b.ne no_trigger
    cmp x10, #1
    b.ne no_trigger
    mov x1, #2
    mov x2, x19
    mov x3, xzr
    bl update
    cbz x0, no_trigger
    adr x27, details
    sub x9, x19, #2
    add x27, x27, x9, lsl #6
    stp x1, x0, [x27]                // this writer's before/after states
    str x2, [x27, #16]
    str x24, [x27, #32]
    isb
    mrs x9, cntvct_el0
    str x9, [x27, #40]
    adr x9, view
    ldr x10, [x9, #8]
    cmp x10, #5
    b.hs assist_test
    // Original fixtures. Only the writer taking an empty doorbell to pending sends an SGI.
    ubfx x9, x1, #24, #16
    cbnz x9, refund
    ubfx x9, x0, #24, #16
    cbz x9, refund
    adr x9, view
    ldr x10, [x9, #8]
    cmp x10, #1
    b.ne ring
    // MERGE holds the bell until both publications are visible.
1:  ldar x10, [x9]
    tst x10, #6
    b.ne 1b
ring:
    bl send_notice
    b refund

#include "help.inc"
refund:
    mov x0, x22
    mov x1, x19
    mov x2, #1
    bl withdraw
    cbz x0, failed
    str xzr, [x22, #MSG]
    str x0, [x22, #CANCELED]
    mrs x9, cntvct_el0
    str x9, [x22, #FINISH]
    str x0, [x25]
    add x9, x22, #STATE
    mov x10, #2
    stlr x10, [x9]
    b side
completed:
    ldr x9, [x22, #MSG]
    ldr x10, [x22, #CANCELED]
    stp x9, x10, [x21]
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
#ifdef EXTERNAL
    cmp x19, #2
    b.hs start_sponsor
#endif
1:  wfe
    b 1b

configure_test:
    ldr x10, [x20]
    adr x9, view+8
    stlr x10, [x9]
    b policy
inject:
    // DURING. Return to the C scheduler with its original observation.
    adr x9, view+24
    mov x10, #1
    stlr x10, [x9]
    adr x9, view
    ldar x10, [x9]
    tst x10, #4
    cset x10, eq
    str x10, [x20]
    b policy
snapshot:
    adr x9, view
    ldar x10, [x9]
    and x11, x10, #31
    lsr x12, x10, #40
    stp x11, x12, [x20]
    b policy
choose:
    ldp x27, x3, [x20]               // chosen job and observed revision
    ldr x9, [x20, #16]
    cmp x9, #1
    b.ne failed
    cmp x27, #4
    b.ne 1f
    ldr x9, [x23, #OTHER_COST]
    cbnz x9, failed
1:  mov x1, #3
    mov x2, x27
    bl update
    cbnz x0, accepted
    ldr x10, [x20, #8]
    lsr x9, x1, #40
    cmp x9, x10
    b.eq failed                      // a malformed decision is not a retry
    adr x9, view
    stp x10, x1, [x9, #56]
    str x27, [x9, #72]
    ldr x9, [x23, #REJECTS]
    add x9, x9, #1
    str x9, [x23, #REJECTS]
    mov x0, #3                       // retry with no timer or budget effect
    b notify
accepted:
    ubfx x28, x0, #8, #16
    cmp x27, #4
    b.ne bind_job
    add x0, x20, #OTHER
    mov x1, #5
    mrs x14, cntfrq_el0
    lsr x14, x14, #2
    b begin_slice
bind_job:
    sub x9, x27, #1
    adr x22, slots
    add x22, x22, x9, lsl #7
    mov x0, x22
    add x1, x23, #OWNER
    mov x2, #-1
    bl select_slice
    cbz x0, failed
    mov x14, x0
    add x0, x20, #COMPILER
    mov x1, #4
    ldr x9, [x22, #FIRST]
    cbnz x9, begin_slice
    ldr x9, [x22, #MSG]
    stp x9, x27, [x0]
    mrs x9, cntvct_el0
    str x9, [x22, #FIRST]
begin_slice:
    cmp x28, #6
    b.hi failed
    ldr x10, [x23, #ORDER]
    add x10, x27, x10, lsl #4
    str x10, [x23, #ORDER]
    isb
    mrs x9, cntvct_el0
    str x9, [x23, #START]
    adr x10, intervals-16
    add x10, x10, x28, lsl #4
    str x9, [x10]
    // Test gates. AFTER releases CPU 3 only once the new slice commits.
    adr x10, view
    ldr x11, [x10, #8]
    cmp x28, #2
    b.ne 2f
    mrs x12, cntfrq_el0
    add x12, x9, x12, lsr #14
    add x13, x10, #32
    stlr x12, [x13]
    cmp x11, #5
    b.hs 3f
    cmp x11, #2
    b.eq 3f
    cmp x11, #3
    b.eq 3f
    b 1f
2:  cmp x28, #3
    b.ne 3f
    cmp x11, #3
    b.ne 3f
1:  add x13, x10, #24
    stlr x9, [x13]
3:  msr cntv_tval_el0, x14
    mov x9, #1
    msr cntv_ctl_el0, x9
    isb
    // Compare the active slice's programmed deadline with the late IRQ.
    adr x10, audit
    mrs x9, cntv_cval_el0
    str x9, [x10, #24]
    b resume

interrupt:
    cbnz x19, failed
    mrs x9, icc_iar1_el1
#ifdef GUARDED
    cmp x9, #27
    b.eq guard_timer
#endif
    cmp x9, #1
    b.ne failed                      // timer exhaustion fails the probe
    msr icc_eoir1_el1, x9
    isb
    adr x10, audit
    ldr x9, [x10, #32]
    add x9, x9, #1
    str x9, [x10, #32]
    mov x1, #6
    mov x2, xzr
    mov x3, xzr
    bl update
    cbz x0, empty_irq
    adr x10, audit
    ldr x9, [x23, #IRQS]
    cbnz x9, 1f
    str x24, [x10, #48]
1:
    ldr x10, [x23, #IRQS]
    cmp x10, #2
    b.hs failed
    adr x9, view+80
    str x1, [x9, x10, lsl #3]
    add x10, x10, #1
    str x10, [x23, #IRQS]
    tbz x1, #5, restore_frame
    tbnz x0, #5, restore_frame       // stale: timer and frame remain live
    msr cntv_ctl_el0, xzr
    isb
    mov x3, #0
    b settle
worker_trap:
    cmp x27, #6
    b.eq yielded
    cmp x27, #3
    b.ne failed
    add x9, x20, #OTHER
    cmp x25, x9
    b.eq pause_job
    ldr x2, [x25, #8]
    cbz x2, failed
    mov x1, #5
    b stop_job
yielded:
    adr x9, view+16
    stlr x24, [x9]
pause_job:
    mov x1, #4
    mov x2, xzr
stop_job:
    mov x3, xzr
    bl update
    cbz x0, failed
    ldr x3, [x25, #8]
    cmp x27, #6
    csel x3, xzr, x3, eq
settle:
    ubfx x9, x1, #8, #16
    adr x10, intervals-16
    add x10, x10, x9, lsl #4
    str x24, [x10, #8]
    ldr x9, [x23, #START]
    sub x2, x24, x9
    add x9, x20, #OTHER
    cmp x25, x9
    b.ne 1f
    str x2, [x23, #OTHER_COST]
    mov x0, #2
    b notify
1:  add x9, x20, #COMPILER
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
    bl stop_slice
    cmp x0, #1
    b.eq notify
    cmp x0, #2
    b.ne failed
    ldr x9, [x25]
    str x9, [x22, #MSG]
    str x24, [x22, #FINISH]
    add x9, x22, #STATE
    stlr x0, [x9]
notify:
    str x0, [x20]
    b policy

#define REPORT_BASE report
#define REPORT_WORDS 8+3*16+16+16+12
// Keep the four original probes' wire format.
#define REPORT_EXTRA help_words
.macro help_words
#ifdef POLICY_VM
    add x11, x11, #34
#ifdef GUARDED
    add x11, x11, #16
#ifdef EXTERNAL
    add x11, x11, #34
#endif
#endif
#else
    ldr x12, [x9, #(57*8)]
    cmp x12, #5
    b.lo 9f
    add x11, x11, #12
9:
#endif
.endm
#include "../inversion/four-return.inc"

.section .data.port, "aw"
.balign 128
bank: .zero 9*FRAME
.balign 128
    .zero 64
report: .zero 64
slots: .zero 3*128
.balign 128
view: .zero 16*8
details: .zero 2*64
intervals: .zero 6*16
audit: .zero 12*8
#ifdef POLICY_VM
vmstats: .zero 22*8
#ifdef GUARDED
guard: .zero 16*8
#endif
.balign 16
#ifdef EXTERNAL
// Sponsor grants and live rights exist before the domain fails.
// A zero high half keeps the recovery endpoint closed.
relief: .quad 0x40230
    .zero 33*8
// Reserve the bottom 272 bytes of CPU 0's private 4 KiB EL1 stack.
#else
vm_frame: .zero FRAME
#endif
#endif
#include "../inversion/four-stacks.inc"
