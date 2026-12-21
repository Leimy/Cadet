// AArch64 QEMU virt. Every CPU boots into a private EL0 scheduler frame.
// x0/x1 from start_cpu and handle are a saved frame and a translation root.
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

boot:
    msr daifset, #15
    msr spsel, #1
    adr x0, stack_top
    mov sp, x0
    bl setup_gic
#ifdef KEEL_NOTIFICATIONS
    bl enable_wake
#endif
    bl enable_mmu
    adr x0, report
    mrs x1, cntfrq_el0
    str x1, [x0]
    bl init_frames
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
    // Wake this CPU's redistributor. Each owns its own PPI 27 and timer.
    mrs x2, mpidr_el1
    and x2, x2, #255
    mov x1, #0x080a0000
    add x1, x1, x2, lsl #17
    ldr w2, [x1, #0x14]
    bic w2, w2, #2
    str w2, [x1, #0x14]
1:  ldr w2, [x1, #0x14]
    tbnz w2, #2, 1b
    add x1, x1, #0x10, lsl #12
    mov w2, #(1 << 27)
    str w2, [x1, #0x80]
    mov w3, #0x80
    strb w3, [x1, #0x41b]
    str w2, [x1, #0x100]
    dsb sy
    mov x0, #1
    msr icc_sre_el1, x0
    isb
    mov x3, #255
    msr icc_pmr_el1, x3
    msr icc_ctlr_el1, xzr
    msr icc_igrpen1_el1, x0
#ifdef KEEL_NOTIFICATIONS
    bl enable_wake
#endif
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
    isb
online:
    adr x0, vectors
    msr vbar_el1, x0
    msr cpacr_el1, xzr
    mrs x0, cntkctl_el1
    orr x0, x0, #2
    msr cntkctl_el1, x0
    isb
    bl local
    bl start_cpu
    b resume
#ifdef KEEL_NOTIFICATIONS
// QEMU virt. Give each CPU one group 1 software interrupt. Like the
// peripheral line, SGI 1 is visible only in the dispatcher's idle call.
enable_wake:
    mrs x0, mpidr_el1
    and x0, x0, #255
    mov x1, #0x080b0000
    add x1, x1, x0, lsl #17
    ldr w2, [x1, #0x80]
    orr w2, w2, #2
    str w2, [x1, #0x80]
    mov w2, #0xc0
    strb w2, [x1, #0x401]
    mov w2, #2
    str w2, [x1, #0x100]
    dsb sy
    mov x2, #0xa0
    msr icc_pmr_el1, x2
    isb
    ret
#endif
local:
    mrs x0, mpidr_el1
    and x0, x0, #255
    cmp x0, #3
    b.hi failed
    adr x9, stack_top
    sub x9, x9, x0, lsl #12
    mov sp, x9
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
    mov x3, #\kind
    b trap
.endm
lower_sync:
    save 0
lower_irq:
    save 1
trap:
    isb
    mrs x2, cntvct_el0
    mov x1, sp
    bl local
    bl handle
resume:
    msr ttbr0_el1, x1
    isb
    mov sp, x0
    ldp x0, x1, [sp, #256]
    msr elr_el1, x0
    msr spsr_el1, x1
    ldp x30, x0, [sp, #240]
    msr sp_el0, x0
    pairs ldp
    add sp, sp, #FRAME
    eret

.global report_failure
report_failure:
    adr x9, report
    str x0, [x9, #16]
__gnat_last_chance_handler:
failed:
    ldr x0, =0x84000008
    hvc #0
    b failed
#include "../nested/gic.inc"
#include "../vectors.inc"
#include "../inversion/four-stacks.inc"
