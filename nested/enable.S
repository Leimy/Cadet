// One CPU, cold direct boot, stage 1 disabled. Identity map only this image.
.section .text.mmu, "ax"
.global enable_mmu
.type enable_mmu, %function
enable_mmu:
    mov x19, x30
    adr x1, _start
    // Enforce Mapping.Build preconditions for both builds. The image must fit one L3 table.
    tst x1, #4095
    b.ne invalid
    lsr x2, x1, #36
    cbnz x2, invalid
    and x2, x1, #0x1fffff
    cmp x2, #492, lsl #12
    b.hi invalid
    adr x0, tables
#ifdef MMU_SPLIT
    mov x2, #1
    bl map_three
    adr x0, tables
    add x0, x0, #3, lsl #12
    adr x1, _start
    mov x2, #2
    bl map_three
    adr x0, tables
    add x0, x0, #6, lsl #12
    adr x1, _start
    mov x2, #3
#else
    mov x2, #0
#endif
    bl map_three
    dsb sy
    mov x0, #0xff                // MAIR[0] = Normal WB, read/write allocate
    msr mair_el1, x0
    ldr x0, =0x180993519         // 36-bit PA, TTBR1 walks off, 39-bit VA, 4 KiB
    msr tcr_el1, x0
    isb
    adr x0, tables
    orr x0, x0, #(1 << 48)
    msr ttbr0_el1, x0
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
    ret x19
invalid:
    b __gnat_last_chance_handler
.size enable_mmu, .-enable_mmu
