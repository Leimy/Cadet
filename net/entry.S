.section .text.boot, "ax"
.global _start, __gnat_last_chance_handler
_start:
    b boot
    nop
    .quad 0x80000, image_size, 2
    .quad 0, 0, 0
    .ascii "ARM\x64"
    .word 0
boot:
    msr daifset, #15
    msr spsel, #1
    adr x0, stack_top
    mov sp, x0
    adr x0, vectors
    msr vbar_el1, x0
    msr cpacr_el1, xzr
    bl setup_gic
    bl prepare
    mov x0, #0xff
    msr mair_el1, x0
    ldr x0, =0x180993519
    msr tcr_el1, x0
    adr x0, cpu_tables
    msr ttbr0_el1, x0
    dsb sy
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
    adr x0, user_top
    msr sp_el0, x0
    adr x0, driver
    msr elr_el1, x0
    mov x0, #0x340
    msr spsr_el1, x0
    mov x0, #0
    eret

#include "../pairs.inc"
lower_sync:
    sub sp, sp, #256
    pairs stp
    str x30, [sp, #240]
    mrs x0, esr_el1
    mrs x1, far_el1
    mov x2, sp
    bl trap
    b restore
lower_irq:
    sub sp, sp, #256
    pairs stp
    str x30, [sp, #240]
    bl interrupt
restore:
    pairs ldp
    ldr x30, [sp, #240]
    add sp, sp, #256
    eret
__gnat_last_chance_handler:
failed:
    mov x0, #0x09000000
    mov w1, #'!'
    str w1, [x0]
1:  wfe
    b 1b
#include "../nested/gic.inc"
#define TIMER_TEST
#include "../vectors.inc"
