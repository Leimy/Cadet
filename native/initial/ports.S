#include "../../kernel/layout.h"
.text
.global _start, create, emit, __gnat_last_chance_handler
_start:
    bl actor
    svc #2
__gnat_last_chance_handler:
    brk #0
// Keep the receipt pointer in the caller's saved registers. No user
// pointer is dereferenced by Keel.
.global delegate, run, collect, yield
create:
    svc #1
    b receipt
delegate:
    mov x6,x2
    svc #3
    b receipt
run:
    mov x6,x2
    svc #4
    b receipt
collect:
    mov x6,x1
    svc #5
receipt:
    stp x0,x1,[x6]
    stp x2,x3,[x6,#16]
    ret
yield:
    svc #6
    ret

.global run_on, read_counter, read_core
run_on:
    mov x6,x3
    svc #7
    b receipt
read_counter:
    isb
    mrs x0,cntvct_el0
    ret
read_core:
    mrs x0,tpidrro_el0
    ret

emit:
    ldr x1,=SERIAL_PAGE
1:  ldr w2,[x1,#24]
    tbnz w2,#5,1b
    str w0,[x1]
    ret
