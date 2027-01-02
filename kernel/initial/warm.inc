// Optional Apple boards. EL0 drains and resets its device owners first.
// Keep this page, the four boot slots and the control block disjoint.
// state[0..4] = accepted, trial, error, console epoch, secondary entry.
// The owning actor chooses only a slot. No EL0 address becomes an EL1 PC.
.equ STATE, 0x703f0000
.equ SLOTS, 0x70500000
.equ BASE,  0x70080000

// Normal Keel text. Entered with the trap lock and IRQs masked.
warm_exit:
    adr x9,initial_frames
    ldr x10,[x9]
#ifdef KEEL_LIVE
    // Only init can request replacement. Never let it select the good bank.
    cmp x10,#0x4b5
    b.ne off
    mov x9,#STATE
    ldr x11,[x9]
    sub x10,x11,#1
    cmp x10,#2
    b.hs off
    mov x10,#3
    sub x10,x10,x11
#else
    sub x11,x10,#1
    cmp x11,#4
    b.hs off
#endif
    mov x19,#STATE
    ldr x19,[x19,#40]
    adr x9,initial_target
    mov x11,#1
1:  add x9,x9,#24
    ldr x12,[x9,#16]
    cbnz x12,off                   // refuse any outstanding assignment
    add x11,x11,#1
    cmp x11,x19
    b.lo 1b
    mov x9,#STATE
    str xzr,[x9,#32]
    add x11,x9,#128
    mov x12,x19
1:  sub x12,x12,#1
    str xzr,[x11,x12,lsl #3]
    cbnz x12,1b
    str xzr,[x9,#16]
    str x10,[x9,#8]
    adr x9,guard
    stlr xzr,[x9]
    dsb ishst
    mov x10,#1
    orr x10,x10,#(1<<16)
    lsl x10,x10,#24               // SGI 1 to every other PE
    msr icc_sgi1r_el1,x10
    isb
    b warm_wait
warm_idle:
    mov x9,#STATE
    ldr x10,[x9,#8]
    cbz x10,.Lwarm_normal
    adr x9,guard
    stlr xzr,[x9]
    b warm_park

// Probe this image's real EL0 entry and stack under the recovery vectors.
// No device or secondary PE is released until init returns the sentinel.
trial_init:
    ldr x0,=first_backing
    ldr x1,=data_template
    bl fresh_memory
    adr x9,warm_accepted
    msr tpidr_el1,x9
    adr x9,initial_frames
    ldp x10,x11,[x9,#248]
    msr sp_el0,x10
    msr elr_el1,x11
    mov x10,#0x340
    msr spsr_el1,x10
    mov x0,#60
    mrs x4,cntfrq_el0
    mov x5,x19
    mov x6,#KEEL_WARM
    eret
warm_accepted:
    adr x0,stack_top
    mov sp,x0
    mov x19,#STATE
    ldr x19,[x19,#40]
    mov x21,#1
    b warm_join

// The fixed, byte-identical handoff page is never overwritten. No stack
// or data from the image being replaced may be used here. Warm_Policy
// is linked inside this page and checked to have no imports or stack use.
.pushsection .handoff,"ax"
.balign 2048
trial_vectors:
    .rept 2
    b trial_reject
    .balign 128
    b trial_irq
    .balign 128
    b trial_reject
    .balign 128
    b trial_reject
    .balign 128
    .endr
    b trial_ack
    .balign 128
    b trial_irq
    .balign 128
    .rept 6
    b trial_reject
    .balign 128
    .endr

// All PEs leave their old tables before the first byte is replaced.
warm_mmu_off:
    msr daifset,#15
    msr cntv_ctl_el0,xzr
    dsb sy
    mrs x9,sctlr_el1
    bic x9,x9,#1
    msr sctlr_el1,x9
    isb
    tlbi vmalle1is
    dsb sy
    isb
    ret
warm_park:
    bl warm_mmu_off
    mov x9,#STATE
    mrs x0,tpidrro_el0
    add x10,x9,#128
    add x10,x10,x0,lsl #3
    stlr x0,[x10]
    dsb sy
    sev
    add x9,x9,#32
1:  ldar x11,[x9]
    cbnz x11,2f
    wfe
    b 1b
2:  stlr xzr,[x10]
    ic iallu
    dsb sy
    isb
    br x11
warm_wait:
    bl warm_mmu_off
    mov x12,#1
    mov x9,#STATE
    add x10,x9,#128
1:  add x10,x10,#8
2:  ldar x11,[x10]
    cmp x11,x12
    b.eq 3f
    wfe
    b 2b
3:  add x12,x12,#1
    cmp x12,x19
    b.lo 1b
    ldr x0,[x9,#8]
#ifdef KEEL_LIVE
    // Only after every old mapping is inactive, snapshot the fixed EL0
    // installation window into the spare bank. Retries bypass this copy.
    mov x1,#0x702c0000
    sub x2,x0,#1
    mov x3,#SLOTS
    add x2,x3,x2,lsl #16
    mov x3,#0x10000
1:  ldp x4,x5,[x1],#16
    stp x4,x5,[x2],#16
    subs x3,x3,#16
    b.ne 1b
    dsb sy
#endif
warm_copy:
    sub x0,x0,#1
    cmp x0,#4
    b.hs warm_halt
    mov x1,#SLOTS
    add x1,x1,x0,lsl #16
    mov x2,#BASE
    mov x3,#0x10000
1:  cmp x3,#0xa000               // skip offset 0x6000..0x6fff
    b.ne 2f
    add x1,x1,#4096
    add x2,x2,#4096
    sub x3,x3,#4096
2:  ldp x4,x5,[x1],#16
    stp x4,x5,[x2],#16
    subs x3,x3,#16
    b.ne 1b
    dsb sy
    ic ialluis
    dsb sy
    isb
    adr x9,trial_vectors
    msr vbar_el1,x9
    mrs x10,cntfrq_el0
    lsr x10,x10,#2               // quarter-second boot deadline
    msr cntv_tval_el0,x10
    mov x21,#1
    msr cntv_ctl_el0,x21
    isb
    msr daifclr,#2
    mov x0,#BASE
    add x0,x0,#4
    br x0

trial_ack:
    mrs x9,esr_el1
    ldr x10,=0x56000002
    cmp x9,x10
    b.ne trial_reject
    cmp x0,#0x4b5
    b.ne trial_reject
    mrs x9,cntv_ctl_el0
    tbnz x9,#2,trial_reject
    msr cntv_ctl_el0,xzr
    isb
    mov x11,#0
    b trial_decide
trial_irq:
    mrs x9,icc_iar1_el1
    msr cntv_ctl_el0,xzr
    isb
    msr icc_eoir1_el1,x9
    mov x11,#1
    b trial_abort
trial_reject:
    mov x11,#2
trial_abort:
    bl warm_mmu_off
trial_decide:
    mov x19,#STATE
    mov x20,x11
    ldp x0,x1,[x19]
    ldp x2,x4,[x19,#16]
    mov x3,x20
    bl warm_policy
    cbz x0,warm_halt
    tbz x0,#8,trial_retry
    and x10,x0,#255
    mov x9,x19
    str x10,[x9]
    str xzr,[x9,#8]
    ldr x10,[x9,#24]
    add x10,x10,#1
    str x10,[x9,#24]
    mrs x10,tpidr_el1
    br x10
trial_retry:
    str x20,[x19,#16]
    str x0,[x19,#8]
    b warm_copy
warm_halt:
    ldr x0,=0x84000008
    hvc #0
    b warm_halt
.ltorg
.popsection
