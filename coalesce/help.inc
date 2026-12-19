// The waits here force particular interleavings in the guest only.
// x28 is a hint captured at publication. No CPU owns the right to ring.
assist_test:
    ubfx x28, x0, #24, #16
    cmp x19, #3
    b.eq helper
    cmp x10, #6
    b.eq check_notice
    cmp x10, #7
    b.eq check_notice
    adr x9, view+24
    stlr x24, [x9]                  // let CPU 3 enter
    cmp x10, #8
    b.eq await_helper
    adr x9, view
1:  ldar x10, [x9]                  // HELP / SOLO resume after drain
    ubfx x10, x10, #24, #16
    cmp x10, x28
    b.eq 1b
    b check_notice

helper:
    cmp x10, #8
    b.ne check_notice
    adr x9, audit+16
    stlr x24, [x9]                  // WAKE races both checks
    b check_notice
await_helper:
    adr x9, audit+16
1:  ldar x10, [x9]
    cbz x10, 1b
    b check_notice

// SOLO. CPU 3 helps on a poll without making a withdrawal. Only after
// CPU 0 dispatches again does CPU 3 withdraw its own still-live call.
solo_poll:
    adr x27, details+64
    ldr x10, [x27, #24]
    adr x9, view
    ldar x0, [x9]
    cbnz x10, 1f
    ubfx x1, x0, #24, #16
    adr x9, audit
    str x0, [x9, #80]
    bl pending_notice
    cbz x0, failed
    bl send_notice
    b no_trigger
1:  tbz x0, #5, no_trigger
    ubfx x10, x0, #8, #16
    cmp x10, #3
    b.eq triggered
    b no_trigger

// Best effort suppression. Even this last check can race an IRQ.
check_notice:
    adr x9, view
    ldar x0, [x9]
    adr x9, audit-16
    str x0, [x9, x19, lsl #3]
    mov x1, x28
    bl pending_notice
    cbz x0, refund
    adr x9, view
    ldr x10, [x9, #8]
    cmp x10, #6
    b.eq race_gate
    cmp x10, #7
    b.ne ring
    cmp x19, #3
    b.eq ring
    add x11, x9, #24
    stlr x24, [x11]
1:  ldar x10, [x9]                  // LATE. New compiler slice has started
    tbz x10, #5, 1b
    ubfx x10, x10, #8, #16
    cmp x10, #4
    b.ne 1b
    b ring

race_gate:
    adr x9, audit+16
    cmp x19, #3
    b.eq 2f
    adr x11, view+24
    stlr x24, [x11]                 // CPU 2 checked, release CPU 3
1:  ldar x10, [x9]
    cbz x10, 1b
    b ring
2:  stlr x24, [x9]                  // both now committed to sending
    b ring

send_notice:
    ldr x10, [x27, #24]
    add x10, x10, #1
    str x10, [x27, #24]
    dsb ishst
    mov x9, #1
    movk x9, #0x100, lsl #16
    msr icc_sgi1r_el1, x9
    isb
    ret

// The GIC was acknowledged. A redundant IRQ has no scheduling effect.
empty_irq:
    adr x10, audit
    ldr x9, [x10, #40]
    add x9, x9, #1
    str x9, [x10, #40]
    str x1, [x10, #56]
    mrs x9, cntv_ctl_el0
    str x9, [x10, #64]
    str x24, [x10, #72]
    mrs x9, cntv_cval_el0
    str x9, [x10, #88]
    b restore_frame
