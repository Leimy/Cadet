#define mux_start quorum_start
#define mux_dispatch port_dispatch
#include "../mux/entry.S"

// The port owns the interprocessor mailbox. Only CPU 0 modifies the book.
// x2 points to the seven-frame bank. The final stats word is a port request.
.section .text.port, "ax"
port_dispatch:
    stp x19, x30, [sp, #-16]!
    mov x19, x2
    bl quorum_dispatch
    ldr x4, [x19, #(STATS+120)]
    cbz x4, port_return
    cmp x4, #1
    b.eq launch
    cmp x4, #2
    b.eq interrupt
    // The controller has returned from revoke. Collect a trusted stop ACK.
    adr x4, mailbox
1:  ldar x5, [x4]
    cmp x5, #2
    b.lo 1b
    ldr x0, [x4, #8]              // generation sent at launch
    ldp x1, x2, [x4, #24]         // start, stop
    sub x1, x2, x1
    mov x3, x19
    bl quorum_ack
    // The port request has been consumed. Report revoke-to-settlement
    // ticks separately from the return to EL0 and the remote stop.
    isb
    mrs x5, cntvct_el0
    adr x4, mailbox
    ldr x6, [x4, #32]
    sub x5, x5, x6
    ldr x6, [x19, #(STATS+88)]
    add x5, x5, x6
    str x5, [x19, #(STATS+120)]
port_return:
    ldp x19, x30, [sp], #16
    ret
launch:
    adr x4, mailbox
    ldr x5, [x19, #(STATS+104)]
    ldr x6, [x19, #(STATS+112)]
    stp x5, x6, [x4, #8]
    dsb sy
    mov x0, #3
    movk x0, #0xc400, lsl #16     // PSCI CPU_ON (64)
    mov x1, #1
    adr x2, secondary
    mov x3, xzr
    hvc #0
    cbnz x0, failed
    adr x4, mailbox
1:  ldar x5, [x4]
    cbz x5, 1b
    b port_return
interrupt:
    dsb ishst
    mov x4, #2                     // target CPU 1, SGI 1
    movk x4, #0x100, lsl #16
    msr icc_sgi1r_el1, x4
    isb
    b port_return

// QEMU virt, GICv3. CPU 1 is dedicated to the fourth EL0 worker.
// Register-only exception handlers, no shared EL1 stack.
secondary:
    msr daifset, #15
    adr x0, secondary_vectors
    msr vbar_el1, x0
    msr cpacr_el1, xzr
    mov x0, #0x080c0000           // CPU 1 redistributor
    ldr w1, [x0, #0x14]
    bic w1, w1, #2
    str w1, [x0, #0x14]
1:  ldr w1, [x0, #0x14]
    tbnz w1, #2, 1b
    add x0, x0, #0x10, lsl #12
    mov w1, #2
    orr w1, w1, #(1 << 27)
    str w1, [x0, #0x80]
    str w1, [x0, #0x100]
    dsb sy
    mov x1, #1
    msr icc_sre_el1, x1
    isb
    mov x2, #255
    msr icc_pmr_el1, x2
    msr icc_ctlr_el1, xzr
    msr icc_igrpen1_el1, x1
    adr x0, tables
    add x0, x0, #12, lsl #12
    movk x0, #5, lsl #48
    msr ttbr0_el1, x0
    mov x0, #0xff
    msr mair_el1, x0
    ldr x0, =0x180993519
    msr tcr_el1, x0
    isb
    tlbi vmalle1
    dsb sy
    isb
    mrs x0, sctlr_el1
    orr x0, x0, #1
    orr x0, x0, #4
    orr x0, x0, #4096
    msr sctlr_el1, x0
    isb
    adr x0, worker_b_top
    msr sp_el0, x0
    adr x0, remote_run
    msr elr_el1, x0
    mov x0, #0x340
    msr spsr_el1, x0
    .irp r,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30
    mov x\r, xzr
    .endr
    eret
secondary_ready:
    // Only the initial EL0 handshake can arm the budget timer.
    mrs x5, elr_el1
    adr x6, remote_loop
    cmp x5, x6
    b.ne failed
    adr x4, mailbox
    ldar x5, [x4]
    cbnz x5, failed
    ldr x5, [x4, #16]
    msr cntv_tval_el0, x5
    mov x5, #1
    msr cntv_ctl_el0, x5
    isb
    mrs x6, cntvct_el0
    str x6, [x4, #24]
    stlr x5, [x4]
    mov x4, xzr
    mov x5, xzr
    mov x6, xzr
    eret
secondary_stop:
    isb
    mrs x6, cntvct_el0
    mrs x5, icc_iar1_el1
    cmp x5, #1
    b.ne failed                    // the test must beat the timer backstop
    cbz x0, failed                 // worker actually ran
    mrs x7, elr_el1
    adr x8, remote_loop
    sub x7, x7, x8
    cmp x7, #4
    b.hi failed
    msr cntv_ctl_el0, xzr
    msr icc_eoir1_el1, x5
    adr x4, mailbox
    str x6, [x4, #32]
    mov x5, #2
    stlr x5, [x4]
1:  wfe
    b 1b

.section .text.vectors, "ax"
.balign 2048
secondary_vectors:
    .rept 8
    b failed
    .balign 128
    .endr
    b secondary_ready
    .balign 128
    b secondary_stop

.section .data.port, "aw"
.balign 64
mailbox:
    .zero 64
