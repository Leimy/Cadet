// SP_EL1 points just past the running frame while EL0 executes.
// A separate EL1 stack is used while SPARK runs. No nested exceptions.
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
.equ NEXT, 544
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
    adr x0, bank
    mov x3, #0x3c0               // EL0t, D/A/I/F masked
    adr x1, client_top
    adr x2, client
    str x1, [x0, #248]
    stp x2, x3, [x0, #256]
    add x0, x0, #FRAME
    adr x1, server_top
    adr x2, server
    str x1, [x0, #248]
    stp x2, x3, [x0, #256]
    adr x1, rounds
    ldr x1, [x1]
    mrs x0, cntvct_el0
    bl ipc_start
#ifdef MMU_ON
    bl enable_mmu
#endif
    b select_frame
.size boot, .-boot

#include "../pairs.inc"
.type lower_sync, %function
lower_sync:
    sub sp, sp, #FRAME
    pairs stp
    mrs x0, sp_el0
    stp x30, x0, [sp, #240]
    mrs x0, elr_el1
    mrs x1, spsr_el1
    stp x0, x1, [sp, #256]
    adr x2, stack_top
    mov sp, x2
    mrs x0, esr_el1
    isb
    mrs x1, cntvct_el0
    adr x2, bank
    bl ipc_dispatch
select_frame:
    adr x0, bank
    ldr x1, [x0, #NEXT]
    cbz x1, restore
    cmp x1, #FRAME
    b.ne terminal
restore:
#ifdef MMU_SPLIT
    // X1 is the validated frame offset. ASIDs 1 and 2 are never recycled.
    adr x2, tables
    add x3, x2, #3, lsl #12
    orr x2, x2, #(1 << 48)
    orr x3, x3, #(2 << 48)
    cmp x1, #0
    csel x2, x2, x3, eq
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

#include "../vectors.inc"
.section .data.bank, "aw"
.balign 16
bank:
    .zero NEXT + 8               // both frames and initial client offset
.section .bss.stacks, "aw", %nobits
.balign 16
    .skip 4096
.global client_top, server_top
client_top:
    .skip 4096
server_top:
