// EL0 initial actor. The boot register arguments include x4 = Hz and x5 = CPUs.
#include "../../kernel/layout.h"
.text
.global _start, __gnat_last_chance_handler, control, uart_start, octet, transmit_word, stamp
_start:
    // x0 = entry argument, x3 = grant, x6 = root renewal period
    mov x1,x4
    mov x2,x5
    mov x4,x6
    bl _ada_start
    svc #2
// The explicit no-argument EL0 stop and GNAT's source/line trap have
// different signatures. Keep distinct symbols even though both trap.
.global desktop_fail
desktop_fail:
__gnat_last_chance_handler:
    brk #0

// Kernel operations take four scalars and return four scalars.
control:
    mov x6,x0
    mov x0,x1
    mov x1,x2
    mov x2,x3
    mov x3,x4
    // Create from our own image, using the requested initial credit.
    cmp x6,#1
    b.ne 1f
    mov x7,x5
    mov x4,x0
    mov x0,#1
    mov x5,#0
    svc #1
    mov x5,x7
    b return_words
1:
    .irp op,2,3,4,5,7,8,9,10,11,12,13,14,17,18,19,20,21,22,23,24,25,26,27,28
    cmp x6,#\op
    b.ne 1f
    svc #\op
    b return_words
1:
    .endr
    brk #0
return_words:
    stp x0,x1,[x5]
    stp x2,x3,[x5,#16]
    ret
.global pause_turn, notify_owner, readable, core
pause_turn:
    svc #6
    ret
// EL0 acq_rel compare-and-swap on one aligned normal-memory word.
.global exchange_if_equal, notify_peer
exchange_if_equal:
1:  ldaxr x3,[x0]
    cmp x3,x1
    b.ne 2f
    stlxr w4,x2,[x0]
    cbnz w4,1b
    mov x0,#1
    ret
2:  clrex
    mov x0,#0
    ret
notify_owner:
    mov x0,#0
notify_peer:
    svc #16
    ret
core:
    mrs x0,tpidrro_el0
    ret
#ifndef APPLE_VZ
readable:
    ldr x4,=SERIAL_PAGE
    ldr w0,[x4,#24]
    ubfx w0,w0,#4,#1
    eor w0,w0,#1
    ret
#endif
stamp:
    isb
    mrs x0,cntvct_el0
    ret

// Arm before the last empty check. The coordinator may wait on any
// peripheral, even if there are no more serial commands this session.
#ifndef APPLE_VZ
.global arm_input
arm_input:
    ldr x4,=SERIAL_PAGE
    mov w0,#80
    str w0,[x4,#56]
    dsb sy
    ldr w0,[x4,#24]
    tbnz w0,#4,1f
    str wzr,[x4,#56]
    dsb sy
    mov x0,#1
    ret
1:  mov x0,#0
    ret

uart_start:
    ldr x4,=SERIAL_PAGE
    str wzr,[x4,#56]
    str wzr,[x4,#52]
    mov w0,#0x70
    str w0,[x4,#44]
    mov w0,#0x301
    str w0,[x4,#48]
    dsb sy
    ret

// Sleep only while the requested FIFO condition is false. A level IRQ
// arriving between the status check and WFI remains pending.
.macro await_fifo bit, mask
    ldr x4,=SERIAL_PAGE
1:  ldr w1,[x4,#24]
    tbz w1,#\bit,2f
    mov w1,#\mask
    str w1,[x4,#56]
    dsb sy
    mov x0,#0
    svc #14
    str wzr,[x4,#56]
    dsb sy
    b 1b
2:
.endm
octet:
    await_fifo 4,80
    ldr w0,[x4]
    and x0,x0,#255
    ret
// A single writer owns the PL011, with its 16-byte FIFO enabled.
// An empty FIFO can accept a whole word without seven extra MMIO exits.
// Otherwise check TXFF before each byte, parking on the TX IRQ as needed.
transmit_word:
    ldr x4,=SERIAL_PAGE
    ldr w1,[x4,#24]
    tbz w1,#7,slow_word
    .rept 8
    and w1,w0,#255
    str w1,[x4]
    lsr x0,x0,#8
    .endr
    ret
slow_word:
    mov x6,x0
    mov x7,#8
3:  await_fifo 5,32
    and w1,w6,#255
    str w1,[x4]
    lsr x6,x6,#8
    subs x7,x7,#1
    b.ne 3b
    ret
#endif
