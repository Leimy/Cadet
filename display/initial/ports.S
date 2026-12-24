// EL0 initial actor. The boot register arguments include x4 = Hz and x5 = CPUs.
#include "../../kernel/layout.h"
.text
.global _start, __gnat_last_chance_handler, control, uart_start, octet, transmit, stamp
_start:
    mov x0,x4
    mov x1,x5
    bl _ada_desktop
    svc #2
__gnat_last_chance_handler:
    brk #0

// Kernel operations take four scalars and return four scalars.
control:
    mov x6,x0
    mov x0,x1
    mov x1,x2
    mov x2,x3
    mov x3,x4
    .irp op,7,8,9,10,11,12,13,14,17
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
stamp:
    isb
    mrs x0,cntvct_el0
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
    mov x0,#1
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
transmit:
    mov x6,x0
    await_fifo 5,32
    str w6,[x4]
    ret
