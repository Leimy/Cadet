// Seven 272-byte frames. SP_EL1 always points just past the active frame.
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
.equ NEXT, 1904
.equ TIMER, 1912
.equ STATS, 1920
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
    bl setup_gic
    mov x3, #0x340             // EL0t, IRQ unmasked
    adr x0, bank
.macro seed role
    adr x1, \role\()_top
    adr x2, \role
    str x1, [x0, #248]
    stp x2, x3, [x0, #256]
    add x0, x0, #FRAME
.endm
    seed client_a
    seed client_b
    seed mux
    seed worker_a
    seed worker_b
    seed cleaner
    seed callback
    bl enable_mmu
    mrs x0, cntvct_el0
    mrs x1, cntfrq_el0
    bl mux_start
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
    sub x7, x5, x6
    cmp x7, #4
    b.ls 1f
    adr x6, cleanup_busy
    sub x5, x5, x6
    cmp x5, #4
    b.hi failed
1:  mov x0, #-1
    b dispatch
.type lower_sync, %function
lower_sync:
    save
    mrs x0, esr_el1
dispatch:
    isb
    mrs x1, cntvct_el0
    adr x2, bank
    bl mux_dispatch
    adr x2, bank
    ldr x3, [x2, #TIMER]
    cbz x3, select_frame
    msr cntv_ctl_el0, xzr
    cmn x3, #1
    b.eq timer_done
    msr cntv_tval_el0, x3
    mov x4, #1
    msr cntv_ctl_el0, x4
timer_done:
    isb
select_frame:
    adr x0, bank
    ldr x1, [x0, #NEXT]
    cmp x1, #1
    b.eq terminal
    mov x4, #FRAME
    udiv x5, x1, x4
    msub x6, x5, x4, x1
    cbnz x6, failed
    cmp x5, #6
    b.hi failed
#ifdef MMU_SPLIT
    csel x5, xzr, x5, eq       // cancel callback in domain A
    cmp x5, #5
    mov x6, #2
    csel x5, x6, x5, eq        // cleanup in the mux domain
    adr x2, tables
    mov x3, #0x3000
    madd x2, x5, x3, x2
    add x5, x5, #1
    orr x2, x2, x5, lsl #48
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
    // All accounting is finished. Emit Session.Report as hex over PL011.
    adr x9, bank + STATS
    mov x10, #0x09000000
    mov x11, #16
1:  ldr x12, [x9], #8
    mov x13, #16
2:  ror x12, x12, #60
    and x14, x12, #15
    cmp x14, #10
    b.lo 3f
    add x14, x14, #39
3:  add x14, x14, #48
    bl putc
    subs x13, x13, #1
    b.ne 2b
    mov x14, #10
    bl putc
    subs x11, x11, #1
    b.ne 1b
    dsb sy
    ldr x0, =0x84000008
    hvc #0
    b failed
putc:
    ldr w15, [x10, #24]
    tbnz w15, #5, putc
    str w14, [x10]
    ret
__gnat_last_chance_handler:
failed:
    wfe
    b failed

#include "../nested/gic.inc"
#include "../vectors.inc"
.section .data.bank, "aw"
.balign 16
bank:
    .zero 2048
.section .bss.stacks, "aw", %nobits
.balign 16
.global client_a_top, client_b_top, mux_top, worker_a_top, worker_b_top
    .skip 2048
callback_top:
    .skip 2048
client_a_top:
    .skip 4096
client_b_top:
    .skip 2048
cleaner_top:
    .skip 2048
mux_top:
    .skip 4096
worker_a_top:
    .skip 4096
worker_b_top:
