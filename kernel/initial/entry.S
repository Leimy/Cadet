// Single execution context donated down a tree of ordinary EL0 actors.
// Uses Keel's native virtual windows and trap frame, with register-only IPC.
#include "../layout.h"
.section .text.boot, "ax"
.global _start, __gnat_last_chance_handler
_start:
    b boot
    nop
    .quad 0x80000, image_size, 2
    .quad 0, 0, 0
    .ascii "ARM\x64"
    .word 0
boot:
    msr daifset, #15
    msr spsel, #1
    adr x0, stack_top
    mov sp, x0
    adr x0, bss_start
    adr x1, bss_end
1:  cmp x0, x1
    b.hs 2f
    stp xzr,xzr,[x0],#16
    b 1b
2:  bl setup_gic
    adr x0, vectors
    msr vbar_el1, x0
    msr cpacr_el1, xzr

    // The board supplies the only initial endowment and count of extra images.
    // No initial actor, credential or account is exempt from preemption.
    mrs x0, cntfrq_el0
    ldr x4,=boot_grant
    ldp x1,x2,[x4]
    ldp x3,x4,[x4,#16]
    bl initial_boot
    adr x0, initial_target
    ldr x1, [x0,#8]
    cbz x1, off
    dsb sy
    msr ttbr0_el1,x1
    mov x0,#0xff
    msr mair_el1,x0
    ldr x0,=0x180993519
    msr tcr_el1,x0
    isb
    tlbi vmalle1
    dsb sy
    isb
    mrs x0,sctlr_el1
    orr x0,x0,#1
    orr x0,x0,#4
    orr x0,x0,#4096
    msr sctlr_el1,x0
    isb
    ldr x0,=first_backing
    ldr x1,=data_template
    bl fresh_memory
    b resume

// EL1-only alias of the loaded data template. Never inherit the caller's
// writable memory. Clear the entire stack even on immediate slot reuse.
.global fresh_memory
fresh_memory:
    mov x2,#WINDOW
1:  ldp x3,x4,[x1],#16
    stp x3,x4,[x0],#16
    subs x2,x2,#16
    b.ne 1b
    mov x2,#STACK_SIZE
2:  stp xzr,xzr,[x0],#16
    subs x2,x2,#16
    b.ne 2b
    ret

#include "../frames.inc"
lower_sync:
    save 0
lower_irq:
    save 1
trap:
    isb
    mrs x1,cntvct_el0
    msr cntv_ctl_el0,xzr
    isb
    mrs x2,tpidr_el1
    sub x1,x1,x2
    adr x0,stack_top
    mov sp,x0
    cbz x3,sync
    mrs x2,icc_iar1_el1
    cmp x2,#1023
    b.eq 1f
    cmp x2,#27
    b.ne failed
    msr icc_eoir1_el1,x2
    isb
1:  mov x0,#0
    b dispatch
sync:
    mrs x0,esr_el1
    lsr x2,x0,#16
    mov x3,#0x5600
    cmp x2,x3
    and x0,x0,#0xffff
    csinv x0,x0,xzr,eq
    cbnz x0, dispatch
    mov x0,#-1
dispatch:
    bl initial_trap

resume:
    adr x9,initial_target
    ldp x0,x1,[x9]
    ldr x2,[x9,#16]
    cbz x2,off
    // Old ASIDs may have different rights now. No other PE runs this root.
    dsb ishst
    msr ttbr0_el1,x1
    isb
    tlbi vmalle1
    dsb ish
    isb
    adr x3,initial_frames
    mov x4,#FRAME
    madd x0,x0,x4,x3
    mrs x3,cntvct_el0
    msr tpidr_el1,x3
    add x2,x2,x3
    msr cntv_cval_el0,x2
    mov x3,#1
    msr cntv_ctl_el0,x3
    isb
    restore_frame

failed:
__gnat_last_chance_handler:
    wfe
    b failed
off:
    ldr x0,=0x84000008
    hvc #0
    b failed

#include "../../nested/gic.inc"
#include "../../vectors.inc"
