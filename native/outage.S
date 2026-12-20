// Test image only. Intercept a marked actor trap before Keel sees it.
// The stopped CPU holds no kernel locks. Other vCPUs run normally.
.section .text.outage,"ax"
outage_trap:
    cbnz x3, 9f
    mrs x4, ttbr0_el1
    lsr x4, x4, #48
    cmp x4, #4
    b.lo 9f
    cmp x4, #18
    b.hi 9f
    ldr x4, [x1,#16]
    mov x5, #0xcade
    cmp x4, x5
    b.ne 9f
    ldr x4, [x1,#24]
    cmp x4,#9
    b.eq 8f
    cmp x4,#8
    b.ne 1f
    // A pending reply from a failed execution must never be imported.
    mov x5,#-999
    str x5,[x1]
1:  mrs x5,cntfrq_el0
    mov x6,#10
    udiv x5,x5,x6
    add x5,x2,x5
2:  isb
    mrs x2,cntvct_el0
    cmp x2,x5
    b.lo 2b
9:  b handle

8:  mov x0,#2
    movk x0,#0x8400,lsl #16
    hvc #0                         // PSCI CPU_OFF, never returns on success
    b report_failure

// Leave the normal entry and trap handler untouched.
#define handle outage_trap
#include "../kernel/entry.S"
