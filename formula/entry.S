#include "../inversion/four-boot.inc"
remote:
interrupt:
vm_exit:
    mov x0, x19
    mov x1, x25
    mov x2, x24
    mov x3, x26
    bl handle
    cbz x0, print_report
    adr x9, vm_frame
    cmp x0, x9
    b.eq run_vm
    cbz x19, policy
caller:
    mov x0, x21
    mov x1, x19
    b resume
run_vm:
#ifndef NATIVE
    // All other code uses general registers only. The VM retains exclusive
    // use of this CPU's FP/SIMD state, including while parked.
    mov x9, #0x300000
    msr cpacr_el1, x9
    adr x9, vm_tables
    orr x9, x9, #(6 << 48)
#else
    adr x9, native_root
    ldr x9, [x9]
#endif
    msr ttbr0_el1, x9
    isb
    mov x25, x0
    b restore_frame
.global report_failure
report_failure:
    adr x9, report
    stp xzr, x0, [x9]
    b print_report
#define REPORT_BASE report
#define REPORT_WORDS 24
#include "../inversion/four-return.inc"

.section .text.user, "ax"
compiler:
other:
spare:
    brk #0

.section .data.port, "aw"
.balign 16
bank: .zero 9*FRAME
.global report, vm_frame
report: .zero 24*8
slots: .zero 3*128
vm_frame: .zero FRAME
#include "../inversion/four-stacks.inc"
