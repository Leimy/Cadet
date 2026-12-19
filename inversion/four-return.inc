policy:
#ifdef GUARDED
    b guard_resume
#else
    mov x0, x20
    mov x1, #5
#endif
resume:
    adr x2, tables
    mov x3, #0x3000
    sub x4, x1, #1
    madd x2, x4, x3, x2
    orr x2, x2, x1, lsl #48
    msr ttbr0_el1, x2
    isb
    mov x25, x0
restore_frame:
    mov sp, x25
    ldp x0, x1, [sp, #256]
    msr elr_el1, x0
    msr spsr_el1, x1
    ldp x30, x0, [sp, #240]
    msr sp_el0, x0
    pairs ldp
    add sp, sp, #FRAME
    eret

terminal:
    adr x9, slots + STATE
    mov x10, #3
1:  ldar x11, [x9]
    cmp x11, #3
    b.ne 1b
    add x9, x9, #128
    subs x10, x10, #1
    b.ne 1b
print_report:
    adr x9, REPORT_BASE
    mov x10, #0x09000000
    mov x11, #(REPORT_WORDS)
#ifdef REPORT_EXTRA
    REPORT_EXTRA
#endif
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
