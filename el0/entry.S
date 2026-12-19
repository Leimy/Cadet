// AArch64 Image, direct boot at EL1. Reuse the probe's EL1 stack.
.section .text.boot, "ax"
.global _start, __gnat_last_chance_handler
_start:
    b boot
    nop
    .quad 0x80000, image_size, 2
    .quad 0, 0, 0
    .ascii "ARM\x64"
    .word 0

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
    adr x0, user_stack_top
    msr sp_el0, x0
    adr x0, user
    msr elr_el1, x0
    mov x0, #0x3c0              // EL0t, D/A/I/F masked
    msr spsr_el1, x0
    eret
.size boot, .-boot

// Keep ELR_EL1 and SPSR_EL1 live in hardware. No nesting or scheduling.
.type lower_sync, %function
lower_sync:
    sub sp, sp, #256
#include "../pairs.inc"
    pairs stp
    stp x30, xzr, [sp, #240]
    mrs x0, esr_el1
    mov x1, sp
    bl dispatch
    ldp x30, x0, [sp, #240]     // X30 and kernel action
    cbnz x0, terminal
    pairs ldp
    add sp, sp, #256
    eret
terminal:
    cmp x0, #1
    b.ne failed
    ldr x0, =0x84000008         // PSCI SYSTEM_OFF
    hvc #0
__gnat_last_chance_handler:
failed:
    wfe
    b failed
.size lower_sync, .-lower_sync

#include "../vectors.inc"
.section .bss.user_stack, "aw", %nobits
.balign 16
    .skip 4096
.global user_stack_top
user_stack_top:
