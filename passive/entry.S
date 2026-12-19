// Use mux's boot header, 5 split mappings, initial frames, UART and PSCI.
// start_clients installs a two-CPU vector table and never returns.
#define mux_start start_clients
#define mux_dispatch failed
#include "../mux/entry.S"

.section .data.port, "aw"
.balign 128
turn: .quad 8                       // generation 1, dormant
.balign 128
gate: .zero 16                      // test rendezvous and common start tick
.balign 128
lanes: .zero 512                    // 256 bytes per CPU, first 128 for SPARK
.equ KEY, 128
.equ RANK, 136
.equ START, 144
.equ READY, 160
.equ DONE, 176

.section .text.port, "ax"
start_clients:
    dsb sy
    mov x0, #3
    movk x0, #0xc400, lsl #16       // PSCI CPU_ON
    mov x1, #1
    adr x2, secondary
    mov x3, xzr
    hvc #0
    cbnz x0, failed
    b cpu_init
secondary:
    msr daifset, #15
    adr x0, passive_vectors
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
    add x0, x0, #3, lsl #12
    movk x0, #2, lsl #48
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
cpu_init:
    adr x0, passive_vectors
    msr vbar_el1, x0
    isb
    bl local_addresses
    adr x9, stack_top
    sub x9, x9, x19, lsl #13
    mov sp, x9
    mov x0, x20
    mov x1, x19
    mrs x2, cntfrq_el0
    mov x3, #50
    lsr x3, x3, x19                 // A receives 20 ms, B 40 ms
    udiv x3, x2, x3
    bl lane_init
    b return_client

// x19 CPU, x20 private accounting state, x21 client frame, x22 actor frame.
local_addresses:
    mrs x19, mpidr_el1
    and x19, x19, #255
    cmp x19, #1
    b.hi failed
    adr x20, lanes
    add x20, x20, x19, lsl #8
    adr x21, bank
    add x22, x21, #(2*FRAME)
    mov x9, #FRAME
    madd x21, x19, x9, x21
    ret

.macro trap kind
    sub sp, sp, #FRAME
    pairs stp
    mrs x0, sp_el0
    stp x30, x0, [sp, #240]
    mrs x0, elr_el1
    mrs x1, spsr_el1
    stp x0, x1, [sp, #256]
    mov x23, #\kind
    b dispatch_local
.endm
sync_local:
    trap 0
irq_local:
    trap 1
dispatch_local:
    isb
    mrs x24, cntvct_el0
    cbz x23, 1f
    mrs x26, icc_iar1_el1           // acknowledge before deasserting the PPI
1:  msr cntv_ctl_el0, xzr
    isb
    mov x25, sp
    bl local_addresses
    adr x9, stack_top
    sub x9, x9, x19, lsl #13
    mov sp, x9
    cbnz x23, timer
    mrs x9, esr_el1
    mov x10, #0x56000000
    cmp x9, x10
    b.ne failed
    cmp x25, x22
    b.eq answer
    cmp x25, x21
    b.ne failed
    ldr x9, [x21, #64]
    cmp x9, #8
    b.eq finish_cpu
    cmp x9, #1
    b.ne failed

    // Offer while the caller is still on its own CPU.
    mov x0, x20
    ldp x1, x2, [x21, #8]
    mov x3, x24
    bl lane_offer
    cbnz x0, posted
    str xzr, [x21]
    b return_client
posted:
    mov x23, x0                     // generation
    str x23, [x20, #KEY]
    adr x9, gate
    cbnz x19, peer_ready
    add x10, x20, #(256+READY)
1:  ldar x11, [x10]
    cmp x11, x23
    b.ne 1b
    mrs x12, cntfrq_el0
    isb
    mrs x13, cntvct_el0
    add x12, x13, x12, lsr #15
    str x12, [x9, #8]
    stlr x23, [x9]
    b contend
peer_ready:
    add x10, x20, #READY
    stlr x23, [x10]
1:  ldar x11, [x9]
    cmp x11, x23
    b.ne 1b
    ldr x12, [x9, #8]
contend:
    // Force opposite winners on two of every four calls. In the other
    // two, both target the same tick and neither has a prescribed lead.
    adr x26, turn
    lsl x27, x23, #3
    and x9, x23, #3
    add x9, x9, x19
    cmp x9, #2
    b.ne 2f
1:  ldar x10, [x26]
    cmp x10, x27
    b.eq 1b
2:  mrs x10, cntvct_el0
    cmp x10, x12
    b.lo 2b

    // Only dormant -> first is contested. The other call stays in
    // its caller frame. No budget or request words share this CAS.
    add x11, x27, #1
    add x11, x11, x19
claim:
    ldaxr x9, [x26]
    cmp x9, x27
    b.ne waiter
    stlxr w10, x11, [x26]
    cbnz w10, claim
    mov x25, #1
    b bind_call
waiter:
    clrex
    add x11, x27, #3
    add x11, x11, x19
    add x12, x27, #7
1:  ldar x9, [x26]                  // acquire saved context after release
    cmp x9, x12
    b.eq refused
    cmp x9, x11
    b.ne 1b
    mov x25, #2
bind_call:
    // Check the two forced orderings before permitting the actor to run.
    and x9, x23, #3
    sub x9, x9, #1
    cmp x9, #1
    b.hi 1f
    eor x9, x9, x19
    add x9, x9, #1
    cmp x9, x25
    b.ne failed
1:  str x25, [x20, #RANK]
    mov x0, x20
    mov x1, x23
    mov x2, x25
    mrs x3, cntvct_el0
    bl lane_bind
    cbz x0, failed
    mov x14, x0
    ldr x9, [x21]
    add x10, x19, x23, lsl #1       // (generation, client) reply tag
    stp x9, x10, [x22]
    str x25, [x22, #16]
    mov x0, x22
    mov x1, #2                     // actor ASID
    b resume

timer:
    cmp x26, #27
    b.ne failed
    msr icc_eoir1_el1, x26
    cmp x25, x22
    b.ne failed
    ldr x9, [x22, #256]
    adr x10, busy
    sub x9, x9, x10
    cmp x9, #4
    b.hi failed
    b settle
answer:
    ldr x9, [x22, #64]
    cmp x9, #2
    b.ne failed
settle:
    ldr x9, [x20, #START]
    sub x2, x24, x9
    mov x0, x20
    ldr x24, [x20, #KEY]
    add x1, x19, x24, lsl #1
    cbnz x23, 1f
    ldr x1, [x22, #8]              // validate the reply's actual token
1:  mov x3, x23
    bl lane_finish
    cmp x0, #1
    b.ne failed
    adr x26, turn
    lsl x27, x24, #3
    ldr x25, [x20, #RANK]
    add x9, x19, x25, lsl #1
    sub x9, x9, #1
    add x9, x9, x27
    ldar x10, [x26]
    cmp x9, x10
    b.ne failed
    cbnz x23, park
    ldp x0, x1, [x22]
    ldr x2, [x22, #16]
    stp x0, x1, [x21]
    stp x2, xzr, [x21, #16]
    cmp x25, #1
    b.ne dormant
    add x9, x27, #4
    sub x9, x9, x19                 // designated waiting CPU alone
    b release
dormant:
    add x9, x27, #8
release:
    stlr x9, [x26]                  // no subsequent reads of the actor frame
    b return_client
park:
    add x9, x27, #7                 // quarantine this interrupted actor
    stlr x9, [x26]
    mov x23, #1
    b fail_call
refused:
    mov x0, x20
    add x1, x19, x23, lsl #1
    mov x2, #0
    mov x3, #2
    mrs x4, cntvct_el0
    bl lane_finish
    cmp x0, #1
    b.ne failed
    mov x23, #2
fail_call:
    ldr x9, [x20, #KEY]
    add x1, x19, x9, lsl #1
    stp xzr, x1, [x21]
    stp xzr, x23, [x21, #16]
return_client:
    mov x0, x21
    mov x1, x19
    mov x14, #0
resume:
    adr x2, tables
    mov x3, #0x3000
    madd x2, x1, x3, x2
    add x1, x1, #1
    orr x2, x2, x1, lsl #48
    msr ttbr0_el1, x2
    isb
    mov sp, x0
    ldp x0, x1, [sp, #256]
    msr elr_el1, x0
    msr spsr_el1, x1
    ldp x30, x0, [sp, #240]
    msr sp_el0, x0
    cbz x14, 1f
    isb
    mrs x9, cntvct_el0
    str x9, [x20, #START]
    msr cntv_tval_el0, x14
    mov x9, #1
    msr cntv_ctl_el0, x9
    isb
1:  pairs ldp
    add sp, sp, #FRAME
    eret

finish_cpu:
    mov x0, x20
    adr x1, bank + STATS
    add x1, x1, x19, lsl #6
    bl lane_summary
    cbz x19, 2f
    add x9, x20, #DONE
    stlr x19, [x9]
1:  wfe
    b 1b
2:  add x9, x20, #(256+DONE)
3:  ldar x10, [x9]
    cbz x10, 3b
    b terminal

.section .text.vectors, "ax"
.balign 2048
passive_vectors:
    .rept 8
    b failed
    .balign 128
    .endr
    b sync_local
    .balign 128
    b irq_local
