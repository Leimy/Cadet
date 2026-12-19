// QEMU virt. CPU 0 hosts the scheduling domain. CPUs 1..3 submit calls
// through independently claimed slots. Layout matches mux/map.ld.
.section .text.boot, "ax"
.global _start, __gnat_last_chance_handler
_start:
    b boot
    nop
    .quad 0x80000, image_size, 2
    .quad 0, 0, 0
    .ascii "ARM\x64"
    .word 0
.equ FRAME, 272
.equ COMPILER, 4*FRAME
.equ OTHER, 5*FRAME
.equ STATE, 64
.equ MSG, 72
.equ POSTED, 80
.equ FIRST, 88
.equ FINISH, 96
.equ BATCHES, 104
.equ CANCELED, 112
.equ ONLINE, 120
// STATE: 0 empty, 1 queued, 2 settled, 3 verified, 4 bound, 5 withdrawing.
// Only queued may be claimed. Bound survives both kinds of interrupt.
.equ QUEUED, 1
.equ BOUND, 4
.equ WITHDRAWING, 5
.equ OWNER, 8
.equ ORDER, 16
.equ REJECTS, 24
.equ IRQS, 32
.equ CUT, 40
.equ OTHER_COST, 48
.equ START, 56

boot:
    msr daifset, #15
    msr spsel, #1
    adr x0, stack_top
    mov sp, x0
    bl setup_gic
    // Enable group 1 SGI 1 beside the timer on CPU 0.
    mov x0, #0x080b0000
    ldr w1, [x0, #0x80]
    orr w1, w1, #2
    str w1, [x0, #0x80]
    // Test fixture can mask the SGI alone. The timer remains deliverable.
    mov w1, #0x40
    strb w1, [x0, #0x41b]
    mov w1, #0x80
    strb w1, [x0, #0x401]
    mov w1, #2
    str w1, [x0, #0x100]
    dsb sy
    adr x0, bank
    mov x3, #0x340
.macro seed pc, top
    adr x1, \top
    adr x2, \pc
    str x1, [x0, #248]
    stp x2, x3, [x0, #256]
    add x0, x0, #FRAME
.endm
#ifndef PRIMARY_ENTRY
#define PRIMARY_ENTRY scheduler
#endif
    seed PRIMARY_ENTRY, worker_b_top
    seed client, client_a_top
    seed client, client_b_top
    seed client, mux_top
    seed compiler, worker_a_top
    seed other, sibling_top
    seed spare, client_a_top
    seed spare, client_b_top
    seed spare, mux_top
    bl enable_mmu
    adr x0, report
    mrs x1, cntfrq_el0
    str x1, [x0]
    dsb sy
    mov x19, #1
1:  mov x0, #3
    movk x0, #0xc400, lsl #16
    mov x1, x19
    adr x2, secondary
    mov x3, xzr
    hvc #0
    cbnz x0, failed
    add x19, x19, #1
    cmp x19, #4
    b.lo 1b
    b online
secondary:
    msr daifset, #15
    msr spsel, #1
    msr cntv_ctl_el0, xzr
    mov x0, #1
    msr icc_sre_el1, x0
    isb
    msr icc_igrpen1_el1, x0
    adr x0, tables
    movk x0, #1, lsl #48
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
online:
    adr x0, vectors
    msr vbar_el1, x0
    msr cpacr_el1, xzr
    mrs x0, cntkctl_el1
    orr x0, x0, #2
    msr cntkctl_el1, x0
    isb
    bl local
    cbz x19, policy
    add x9, x22, #ONLINE
    stlr x19, [x9]
    str x19, [x21]
    b caller

// x19 CPU, x20 frame bank, x21 local client, x22 local loan, x23 report
local:
    mrs x19, mpidr_el1
    and x19, x19, #255
    cmp x19, #3
    b.hi failed
    adr x20, bank
    mov x9, #FRAME
    madd x21, x19, x9, x20
    adr x23, report
    adr x22, slots - 128
    add x22, x22, x19, lsl #7
    ret

#include "../pairs.inc"
.macro save kind
    sub sp, sp, #FRAME
    pairs stp
    mrs x0, sp_el0
    stp x30, x0, [sp, #240]
    mrs x0, elr_el1
    mrs x1, spsr_el1
    stp x0, x1, [sp, #256]
    mov x26, #\kind
    b trap
.endm
lower_sync:
    save 0
lower_irq:
    save 1
trap:
    isb
    mrs x24, cntvct_el0
    mov x25, sp
    bl local
    adr x9, stack_top
    sub x9, x9, x19, lsl #12
    mov sp, x9
    ldr x27, [x25, #64]
#ifdef POLICY_VM
    adr x9, vm_frame
    cmp x25, x9
    b.eq vm_exit
#endif
    cbnz x26, interrupt
    mrs x9, esr_el1
    mov x10, #0x56000000
    cmp x9, x10
    b.ne failed
    cbnz x19, remote
