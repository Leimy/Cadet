// Shared EL0 trap frame. The kernel stack pointer is just above the
// selected saved frame while in EL0. Switch stacks before calling Ada/C.
.equ FRAME, 272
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

.macro restore_frame
    mov sp, x0
    ldp x0, x1, [sp, #256]
    msr elr_el1, x0
    msr spsr_el1, x1
    ldp x30, x0, [sp, #240]
    msr sp_el0, x0
    pairs ldp
    add sp, sp, #FRAME
    eret
.endm
