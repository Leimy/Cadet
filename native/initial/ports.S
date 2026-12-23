#include "../../kernel/layout.h"
.text
.global _start, create, emit, __gnat_last_chance_handler
_start:
    bl actor
    svc #2
__gnat_last_chance_handler:
    brk #0
// AAPCS64 out parameter in x5 belongs to the user runtime. The kernel
// only passes registers, and never dereferences a user pointer.
create:
    svc #1
    stp x0,x1,[x5]
    stp x2,x3,[x5,#16]
    ret

emit:
    ldr x1,=SERIAL_PAGE
1:  ldr w2,[x1,#24]
    tbnz w2,#5,1b
    str w0,[x1]
    ret
