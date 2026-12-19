// Three 272-byte frames. SP_EL1 always points just past the active frame.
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
.equ NEXT, 816
.equ TIMER, 824
.equ LAUNCH, 832
.type boot, %function
boot:
    msr daifset, #15
    mrs x0, CurrentEL
    cmp x0, #4
    b.ne failed
    msr spsel, #1
    adr x0, stack_top
    mov sp, x0
    msr cpacr_el1, xzr
    adr x0, vectors
    msr vbar_el1, x0
    isb
#ifdef TIMER_TEST
    bl setup_gic
    mov x3, #0x340              // EL0t, IRQ unmasked
#else
    mov x3, #0x3c0
#endif
    adr x0, bank
    adr x4, bank + LAUNCH
.macro seed role
    adr x1, \role\()_top
    adr x2, \role
    str x1, [x0, #248]
    stp x2, x3, [x0, #256]
    add x0, x0, #FRAME
.endm
    seed client
    seed mux
    stp x1, x2, [x4]
    seed compiler
    stp x1, x2, [x4, #16]
#ifdef MANUAL
    adr x1, client_top
    sub x1, x1, #2048          // callback uses lower half of client stack page
    adr x2, cancel_handler
    adr x4, bank + 1136
    stp x1, x2, [x4]
#endif
    bl enable_mmu
    adr x1, rounds
    ldr x1, [x1]
    mrs x0, cntvct_el0
    bl ipc_start
    b select_frame
.size boot, .-boot

#include "../pairs.inc"
.macro save
    sub sp, sp, #FRAME
    pairs stp
    mrs x0, sp_el0
    stp x30, x0, [sp, #240]
    mrs x0, elr_el1
    mrs x1, spsr_el1
    stp x0, x1, [sp, #256]
    adr x2, stack_top
    mov sp, x2
.endm
#ifdef TIMER_TEST
lower_irq:
    save
    mrs x4, icc_iar1_el1
    cmp x4, #27
    b.ne failed
    mrs x5, cntv_ctl_el0
    msr cntv_ctl_el0, xzr
    isb
    msr icc_eoir1_el1, x4
    tbz x5, #2, select_frame
    // Test assertion on every backend: IRQ must interrupt the EL0 spin loop.
    mrs x5, elr_el1
    adr x6, busy
    sub x5, x5, x6
    cmp x5, #4
    b.hi failed
    mov x0, #-1
    b dispatch
#endif
.type lower_sync, %function
lower_sync:
    save
    mrs x0, esr_el1
dispatch:
    isb
    mrs x1, cntvct_el0
    adr x2, bank
    bl ipc_dispatch
    adr x2, bank
    ldr x3, [x2, #TIMER]
    cbz x3, select_frame
#ifdef TIMER_TEST
    msr cntv_ctl_el0, xzr
    cmp x3, #1
    b.ne timer_done
    mrs x4, cntfrq_el0
    mov x5, #50
    udiv x4, x4, x5             // client requests a 20 ms one-shot
    msr cntv_tval_el0, x4
    msr cntv_ctl_el0, x3
timer_done:
    isb
#else
    b failed
#endif
select_frame:
    adr x0, bank
    ldr x1, [x0, #NEXT]
    cbz x1, restore
    cmp x1, #FRAME
    b.eq restore
#ifdef MANUAL
    cmp x1, #864
    b.eq restore
#endif
    cmp x1, #544
    b.ne terminal
restore:
#ifdef MMU_SPLIT
    adr x2, tables
    mov x3, #1
    cbz x1, install
#ifdef MANUAL
    cmp x1, #864
    b.eq install                // handler runs in client domain
#endif
    add x2, x2, #3, lsl #12
    mov x3, #2
    cmp x1, #FRAME
    b.eq install
    add x2, x2, #3, lsl #12
    mov x3, #3
install:
    orr x2, x2, x3, lsl #48
    msr ttbr0_el1, x2
    isb
#endif
    add x0, x0, x1
    mov sp, x0
    ldp x0, x1, [sp, #256]
    msr elr_el1, x0
    msr spsr_el1, x1
    ldp x30, x0, [sp, #240]
    msr sp_el0, x0
    pairs ldp
    add sp, sp, #FRAME
    eret
.size lower_sync, .-lower_sync
terminal:
    cmp x1, #1
    b.ne failed
    ldr x0, =0x84000008
    hvc #0
__gnat_last_chance_handler:
failed:
    wfe
    b failed

#ifdef TIMER_TEST
#include "gic.inc"
#endif
#include "../vectors.inc"
.section .data.bank, "aw"
.balign 16
bank:
    .zero 1152
.section .bss.stacks, "aw", %nobits
.balign 16
.global client_top, mux_top, compiler_top
    .skip 4096
client_top:
    .skip 4096
mux_top:
    .skip 4096
compiler_top:
