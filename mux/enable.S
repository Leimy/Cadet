// One CPU, cold direct boot, stage 1 disabled. Identity map this image and the kernel UART.
.section .text.mmu, "ax"
.global enable_mmu
.type enable_mmu, %function
enable_mmu:
    mov x19, x30
    adr x1, _start
    // Enforce Mapping.Build preconditions for both builds. The image must fit one L3 table.
    tst x1, #4095
    b.ne invalid
    lsr x2, x1, #30
    cmp x2, #1
    b.ne invalid
    and x2, x1, #0x1fffff
    cmp x2, #482, lsl #12
    b.hi invalid
    adr x0, uart_l2
    mov x1, #256
1:  stp xzr, xzr, [x0], #16
    subs x1, x1, #1
    b.ne 1b
    adr x0, uart_l2
    ldr x1, =0x0060000009000705  // QEMU virt PL011 block, EL1 RW, XN, MAIR[1] Device
    str x1, [x0, #576]
    adr x21, tables
#ifdef MMU_SPLIT
    mov x20, #1
#else
    mov x20, #0
#endif
2:  mov x0, x21
    adr x1, _start
    mov x2, x20
    bl map_mux
#ifdef MMU_SPLIT
    add x21, x21, #3, lsl #12
    add x20, x20, #1
    cmp x20, #5
    b.ls 2b
#endif
#ifdef POLICY_VM
    // The extra service table is built for the fixed virt image only.
    adr x1, _start
    ldr x2, =0x40080000
    cmp x1, x2
    b.ne invalid
    adr x0, vm_tables
    bl map_policy
#ifdef GUARDED
    adr x0, recovery_tables
    adr x1, _start
    bl map_recovery
#ifdef EXTERNAL
    adr x0, replacement_tables
    adr x1, _start
    bl map_replacement
#endif
#endif
#endif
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
