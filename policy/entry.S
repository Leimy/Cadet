#include "../coalesce/entry.S"

// One synchronous service endpoint. x20 is the blocked supervisor frame.
// vmstats starts after the 112 words of the four-CPU cancellation report.
.section .text.service, "ax"
.equ INNER, 64
.equ ARENA, 72
.equ FUND, 80
.equ LEFT, 88
.equ CALLS, 96
.equ RETIRED, 104
.equ TIMERS, 112
.equ DEBIT, 120
.equ ELAPSED, 128
.equ SINCE, 136
.equ LIMIT, 144
.equ CAUSE, 152
.equ REAL_CALLS, 160
.equ REAL_COST, 168

vm_report:
    adr x9, vmstats
    mov x10, x20
    mov x11, #4
1:  ldp x12, x13, [x10], #16
    stp x12, x13, [x9], #16
    subs x11, x11, #1
    b.ne 1b
#ifdef EXTERNAL
    b settle_replacement
#else
    b terminal
#endif

vm_call:
    adr x21, vmstats
    adr x22, vm_frame
    ldr x9, [x21, #RETIRED]
    cbnz x9, unavailable
    ldr x10, [x21, #CALLS]
    cbnz x10, 1f
    // One fixed domain reserve for the whole run, including benchmarking.
    ldr x9, [x23]
    lsr x9, x9, #2
    stp x9, x9, [x21, #FUND]
    adr x9, vm_top
    adr x11, worker
    stp x9, x11, [x22, #248]
    mov x9, #0x340
    str x9, [x22, #264]
1:  ldr x9, [x21, #LEFT]
    cbz x9, unavailable
    add x10, x10, #1
    str x10, [x21, #CALLS]
    ldp x11, x12, [x20]
    ldr x13, [x20, #16]
    stp x11, x12, [x22]
    str x13, [x22, #16]
    // INIT and the entire local batch have a larger test grant.
    // Actual decisions and IPC samples have the same 2 ms ceiling.
    ldr x12, [x23]
    mov x13, #10
    mov x14, #500
    cmp x11, #2
    csel x13, x13, x14, lo
    udiv x12, x12, x13
    cmp x9, x12
    csel x12, x9, x12, lo
    str x12, [x21, #LIMIT]
    // Only this pinned EL0 principal has access to the FP/SIMD bank.
    mov x9, #0x300000
    msr cpacr_el1, x9
    adr x9, vm_tables
    orr x9, x9, #(6 << 48)
    msr ttbr0_el1, x9
    isb
    mrs x9, cntvct_el0
    str x9, [x21, #SINCE]
    add x9, x9, x12
    msr cntv_cval_el0, x9
    mov x9, #1
    msr cntv_ctl_el0, x9
    isb
    mov x25, x22
    b restore_frame

vm_exit:
    msr cpacr_el1, xzr
    adr x21, vmstats
    mov x28, #0
    cbz x26, 1f
    mrs x9, icc_iar1_el1
    cmp x9, #27
    b.ne failed
    msr cntv_ctl_el0, xzr
    isb
    msr icc_eoir1_el1, x9
    isb
    mov x28, #1
    str x28, [x21, #TIMERS]
    b 2f
1:  msr cntv_ctl_el0, xzr
    isb
    mrs x9, esr_el1
    mov x10, #0x56000000
    cmp x9, x10
    ccmp x27, #13, #0, eq
    b.eq 2f
    str x9, [x21, #CAUSE]
    mov x28, #2
2:  ldr x9, [x21, #SINCE]
    sub x2, x24, x9
    ldr x1, [x21, #LIMIT]
    cmp x2, x1
    b.lo 3f
    cbnz x28, 3f
    mov x28, #3                    // late reply beat IRQ delivery
3:  ldr x10, [x21, #ELAPSED]
    add x10, x10, x2
    str x10, [x21, #ELAPSED]
    ldr x0, [x21, #LEFT]
    bl charge_service
    ldr x9, [x21, #LEFT]
    sub x9, x9, x0
    str x9, [x21, #LEFT]
    ldr x9, [x21, #DEBIT]
    add x9, x9, x0
    str x9, [x21, #DEBIT]
    ldr x9, [x20]
    cmp x9, #3
    b.lo 4f
    ldp x10, x11, [x21, #REAL_CALLS]
    add x10, x10, #1
    add x11, x11, x0
    stp x10, x11, [x21, #REAL_CALLS]
4:  cbnz x28, retire
    cmp x9, #1
    b.ne 5f
    ldr x10, [x25, #8]
    str x10, [x21, #INNER]
5:  ldr x10, [x25, #16]
    str x10, [x21, #ARENA]
    ldr x0, [x25]
    b notify
retire:
    str x28, [x21, #RETIRED]
unavailable:
    mov x0, #-1
    b notify
