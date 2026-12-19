// Four groups of four 128-byte slots. Lower-EL AArch64 sync and optional IRQ.
.section .text.vectors, "ax"
.balign 2048
.type vectors, %object
vectors:
.rept 8
    b failed
    .balign 128
.endr
    b lower_sync
    .balign 128
#ifdef TIMER_TEST
    b lower_irq
#else
    b failed
#endif
    .balign 128
.rept 6
    b failed
    .balign 128
.endr
.size vectors, .-vectors

