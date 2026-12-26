// QEMU virt, GICv3, CPU 0. Only used before enabling stage 1.
// Virtual timer PPI 27 is the sole enabled interrupt.
setup_gic:
    msr cntv_ctl_el0, xzr
#ifdef APPLE_VZ
    mov x0, #0x10000000
    ldr x1, =0x10010000
#else
    mov x0, #0x08000000
    mov x1, #0x080a0000
#endif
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
    mov w2, #0x13
    str w2, [x0]
    dsb sy
    mov x2, #1
    msr icc_sre_el1, x2
    isb
    mov x3, #255
    msr icc_pmr_el1, x3
    msr icc_ctlr_el1, xzr
    msr icc_igrpen1_el1, x2
    isb
    ret
