// All CPUs share one protected context table. Only the initial caller
// starts runnable. Secondary PEs wait for an explicit EL0 assignment.
#include "../layout.h"
#include "../smp.h"
#ifdef APPLE_VZ
#define PA(x) (x + 0x30000000)
.section .supervisor,"a"
    .space 128*8
    .set phys,0x70080000
    .rept 8
    .quad phys | 0x40000000000783
    .set phys,phys+4096
    .endr
    .rept 24
    .quad phys | 0x60000000000703
    .set phys,phys+4096
    .endr
    .space 352*8
#else
#define PA(x) x
#endif
.section .text.boot, "ax"
.global _start, __gnat_last_chance_handler
_start:
    b boot
#ifdef KEEL_WARM
    b warm_boot
#else
    nop
#endif
    .quad 0x80000, image_size, 2
    .quad 0, 0, 0
    .ascii "ARM\x64"
    .word 0
boot:
    msr daifset,#15
#ifdef KEEL_WARM
    mov x21,#0
    mov x9,#0x703f0000
    mov x10,#1
    stp x10,xzr,[x9]
    stp xzr,xzr,[x9,#16]
warm_boot:                          // x21 = 1 on a handoff
#endif
    msr spsel,#1
    adr x0, stack_top
    mov sp,x0
    msr tpidrro_el0,xzr
    adr x0,bss_start
    adr x1,bss_end
1:  cmp x0,x1
    b.hs 2f
    stp xzr,xzr,[x0],#16
    b 1b
2:
#ifdef KEEL_WARM
    cbz x21,1f
    ldr x19,=boot_grant
    ldr x19,[x19,#48]
    b online
1:
#endif
    bl setup_gic
#ifdef APPLE_VZ
    // The board selects one of two console INTx lines, 71 or 72.
    mov x0,#0x10000000
    ldr x2,=boot_grant
    ldr x2,[x2,#56]
    and x2,x2,#1
    mov w1,#128
    lsl w1,w1,w2
    str w1,[x0,#0x88]
    mov w3,#0xc0
    add x4,x0,#0x447
    strb w3,[x4,x2]
    mov x4,#0x6238
    add x4,x0,x4
    str xzr,[x4,x2,lsl #3]
    str w1,[x0,#0x108]
    // Optional slot 1, INTx 65. Leave masked until its owner rearms it.
    ldr x2,=boot_grant
    ldr x2,[x2,#32]
    tbz x2,#2,1f
    orr w1,w1,#2
    str w1,[x0,#0x88]
    mov w2,#0xc0
    strb w2,[x0,#0x441]
    mov x2,#0x6208
    str xzr,[x0,x2]
#else
    // CPU 0 owns the PL011 line. Its owner controls the UART mask.
    ldr x0,=boot_grant
    ldr x0,[x0,#32]
    cbz x0,1f
    mov x0,#0x08000000
    ldr w1,[x0,#0x84]
    orr w1,w1,#2
    str w1,[x0,#0x84]
    mov w1,#0xc0
    strb w1,[x0,#0x421]
    mov x2,#0x6108
    str xzr,[x0,x2]
    mov w1,#2
    str w1,[x0,#0x104]
    // Optional board SPI 36. Stay masked until the owner arms it.
    ldr x2,=boot_grant
    ldr x2,[x2,#32]
    tbz x2,#1,1f
    ldr w1,[x0,#0x84]
    orr w1,w1,#16
    str w1,[x0,#0x84]
    mov w1,#0xc0
    strb w1,[x0,#0x424]
    mov x2,#0x6120
    str xzr,[x0,x2]
#endif
1:  bl local_gic
    dsb sy
#ifdef APPLE_VZ
    ldr x20,=boot_grant
    ldr x20,[x20,#48]
    cmp x20,#4
    b.lo failed
    cmp x20,#MAX_CPUS
    b.hi failed
#endif
    mov x19,#1
power:
    ldr x0,=0xc4000003
#ifdef APPLE_VZ
    // VZ numbers all CPUs consecutively in Aff0.
    mov x1,x19
#else
    and x1,x19,#15
    lsr x3,x19,#4
    orr x1,x1,x3,lsl #8
#endif
    adr x2,secondary
    mov x3,x19
    hvc #0
#ifndef APPLE_VZ
    cmn x0,#2
    b.eq online
#endif
    cbnz x0,failed
    add x19,x19,#1
#ifdef APPLE_VZ
    cmp x19,x20
#else
    cmp x19,#MAX_CPUS
#endif
    b.lo power
online:
#ifdef KEEL_WARM
    mov x9,#0x703f0000
    str x19,[x9,#40]
#endif
    mrs x0,cntfrq_el0
    ldr x4,=boot_grant
    ldp x5,x7,[x4,#32]
    ldp x1,x2,[x4]
    ldp x3,x4,[x4,#16]
    mov x6,x19
    bl initial_boot
    adr x0,initial_target
    ldr x1,[x0,#8]
#ifdef KEEL_WARM
    cbz x21,1f
    cbz x1,trial_reject
#if KEEL_WARM == 3
    // Negative control. The replacement never reaches its first actor.
0:  wfi
    b 0b
#elif KEEL_WARM == 4
    brk #4
#endif
1:
#endif
    cbz x1,off
    bl enable
#ifdef KEEL_WARM
    cbnz x21,trial_init
warm_join:
    adr x0,vectors
    msr vbar_el1,x0
    isb
    mov x9,#0x703f0000
    ldr x10,[x9,#24]
    ldr x11,[x9,#16]
    lsl x10,x10,#16
    orr x10,x10,x11,lsl #8
    add x10,x10,#KEEL_WARM
#ifdef KEEL_LIVE
    orr x10,x10,#(1<<62)            // opt-in init ticket, not a renewal period
#endif
    adr x11,initial_frames
    str x10,[x11,#48]                // board-specific init argument x6
    cbz x21,1f
    adr x10,secondary
    add x9,x9,#32
    stlr x10,[x9]
    dsb sy
    sev
1:
#endif
    ldr x0,=first_backing
    ldr x1,=data_template
    bl fresh_memory
    adr x1,gate
    mov x0,#1
    stlr x0,[x1]
    dsb sy
    sev
    adr x1,joined
1:  ldar x2,[x1]
    cmp x2,x19
    b.hs 2f
    wfe
    b 1b
2:  adr x9,initial_target
    ldp x0,x1,[x9]
    ldr x2,[x9,#16]
    b resume

secondary:
#ifdef KEEL_WARM
    mov x21,#0
#endif
    msr daifset,#15
    msr spsel,#1
    msr tpidrro_el0,x0
    bl stack
    bl local_gic
    adr x1,gate
1:  ldar x2,[x1]
    cbnz x2,2f
    wfe
    b 1b
2:  adr x0,initial_target
    ldr x1,[x0,#8]
    bl enable
    adr x1,joined
1:  ldaxr x2,[x1]
    add x2,x2,#1
    stlxr w3,x2,[x1]
    cbnz w3,1b
    dsb ish
    sev
    b idle

stack:
    mrs x2,tpidrro_el0
    ldr x9,=PA(0x40304000)
    add x9,x9,x2,lsl #14
    mov sp,x9
    ret

local_gic:
    msr cntv_ctl_el0,xzr
    mrs x2,tpidrro_el0
#ifdef APPLE_VZ
    ldr x1,=0x10010000
#else
    mov x1,#0x080a0000
#endif
    add x1,x1,x2,lsl #17
    ldr w2,[x1,#0x14]
    bic w2,w2,#2
    str w2,[x1,#0x14]
1:  ldr w2,[x1,#0x14]
    tbnz w2,#2,1b
    add x1,x1,#0x10,lsl #12
    mov w2,#(1<<27)
    orr w2,w2,#2
    str w2,[x1,#0x80]
    mov w3,#0x80
    strb w3,[x1,#0x41b]
    mov w3,#0xc0
    strb w3,[x1,#0x401]
    str w2,[x1,#0x100]
    dsb sy
    mov x0,#1
    msr icc_sre_el1,x0
    isb
    mov x3,#0xa0
    msr icc_pmr_el1,x3
    msr icc_ctlr_el1,xzr
    msr icc_igrpen1_el1,x0
    isb
    ret

enable:
#ifdef KEEL_WARM
    cbnz x21,1f                     // retain trial fault and timer vectors
#endif
    adr x0,vectors
    msr vbar_el1,x0
1:
    msr cpacr_el1,xzr
    mrs x0,cntkctl_el1
    orr x0,x0,#2
    msr cntkctl_el1,x0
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
    ret

// x0 = unshifted 8-bit ASID. All EL0 leaves are non-global.
.global invalidate_asid
invalidate_asid:
    lsl x0,x0,#48
    dsb ishst
    tlbi aside1is,x0
    dsb ish
    isb
    ret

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

// Copy the constructor's staging windows to a reserved vacant slot.
.global seal_image
seal_image:
    ldr x2,=PA(0x402c0000)
    mov x3,x0
    mov x4,#WINDOW
1:  ldp x5,x6,[x2],#16
    stp x5,x6,[x3],#16
    subs x4,x4,#16
    b.ne 1b
    mrs x4,ctr_el0
    ubfx x4,x4,#16,#4
    mov x5,#4
    lsl x5,x5,x4
1:  dc cvau,x0
    add x0,x0,x5
    cmp x0,x3
    b.lo 1b
    dsb ish
    ic ialluis
    dsb ish
    isb
    mov x0,x1
    mov x1,x2
    mov x6,x30
    bl fresh_memory
    mov x30,x6
    ldr x1,=PA(0x402e0000)
    sub x0,x0,#STACK_SIZE
    mov x2,#4096
1:  ldp x3,x4,[x1],#16
    stp x3,x4,[x0],#16
    subs x2,x2,#16
    b.ne 1b
    ret

.global wake_core
wake_core:
    lsr x1,x0,#4
    and x0,x0,#15
    mov x2,#1
    lsl x0,x2,x0
#ifdef APPLE_VZ
    // RangeSelector chooses the 16-CPU bank within the same Aff0 range.
    orr x0,x0,x1,lsl #44
#else
    orr x0,x0,x1,lsl #16
#endif
    orr x0,x0,#(1<<24)
    dsb ishst
    msr icc_sgi1r_el1,x0
    isb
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
    bl stack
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
    cbnz x0,dispatch
    // Existing native EL0 ABI uses SVC 0 and the selector in saved x8.
    cmp x8,#9
    b.eq 1f
    cmp x8,#20
    b.eq 2f
    cmp x8,#21
    b.eq 3f
    cmp x8,#22
    b.eq 4f
    mov x0,#-1
    b dispatch
1:  mov x0,#2
    b dispatch
2:  mov x0,#15
    b dispatch
3:  mov x0,#16
    b dispatch
4:  mov x0,#21
dispatch:
    bl lock
#ifdef KEEL_WARM
    mov x19,x0
#endif
    mrs x2,tpidrro_el0
    mrs x3,tpidr_el1
    add x3,x3,x1
    bl initial_trap
    b selected

// No user code, UART transfer or interrupt wait holds this lock.
lock:
    adr x9,guard
1:  ldaxr x10,[x9]
    cbnz x10,1b
    mov x10,#1
    stxr w11,x10,[x9]
    cbnz w11,1b
    ret
selected:
    adr x9,initial_target
    mrs x8,tpidrro_el0
    mov x10,#24
    madd x9,x8,x10,x9
    ldp x0,x1,[x9]
    ldr x2,[x9,#16]
#ifdef KEEL_WARM
    cbnz x2,1f
    cbnz x8,warm_idle
    cmp x19,#2                     // init's ordinary Exit only
    b.eq warm_exit
.Lwarm_normal:
1:
#endif
    // Leave the old root BEFORE another CPU can retire its table.
    // An idle PE uses the permanent init root with init's own tag.
    cbnz x1,1f
    ldr x1,=initial_tables
    orr x1,x1,#(128 << 48)
1:  dsb ishst
    msr ttbr0_el1,x1
    isb
    adr x9,guard
    stlr xzr,[x9]
    tbnz x2,#62,throttled
    tbnz x2,#63,park_actor
    cbnz x2,resume
    cbnz x8,idle
    b off
throttled:
    // Only the preemption timer is unmasked in the priority register.
    // The trap lock is free and other CPUs may finish their own turns.
    adr x9,initial_alarm
    ldr x9,[x9,x8,lsl #3]
    msr cntv_cval_el0,x9
    mov x9,#1
    msr cntv_ctl_el0,x9
    isb
1:  dsb sy
    wfi
    mrs x9,icc_iar1_el1
    cmp x9,#1023
    b.eq 1b
    cmp x9,#27
    b.ne failed
    msr cntv_ctl_el0,xzr
    msr icc_eoir1_el1,x9
    isb
    bic x2,x2,#(1<<62)
    b resume
park_actor:
    // The low bits hold the parked actor's remaining ticks.
    bl sleep
    bic x2,x2,#(1<<63)
    b resume
idle:
    bl sleep
    bl lock
    b selected
sleep:
    mov x9,#255
    msr icc_pmr_el1,x9
    isb
    dsb sy
    wfi
    mrs x9,icc_iar1_el1
    cmp x9,#1023
    b.eq 1f
#ifdef APPLE_VZ
    cmp x9,#65
#else
    cmp x9,#36
#endif
    b.ne 2f
    // Level interrupt. Mask before EOI even when the owner has no credit.
    // Only CPU 0 receives this line. Latch a sequence across unrelated waits.
    ldr x10,=device_enable
#ifdef APPLE_VZ
    mov w11,#2
#else
    mov w11,#16
#endif
    str w11,[x10,#0x80]
    dsb sy
    adr x10,device_events
    ldr x11,[x10]
    add x11,x11,#1
    stlr x11,[x10]
2:  msr icc_eoir1_el1,x9
1:  mov x9,#0xa0
    msr icc_pmr_el1,x9
    isb
    ret

resume:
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
#ifdef KEEL_WARM
    mrs x9,vbar_el1
    adr x10,trial_vectors
    cmp x9,x10
    b.eq trial_reject
#endif
off:
    ldr x0,=0x84000008
    hvc #0
1:  wfe
    b 1b
#ifdef KEEL_WARM
#include "warm.inc"
#endif
.ltorg
#include "../../nested/gic.inc"
#include "../../vectors.inc"
.data
.balign 8
joined: .quad 1
.bss
.balign 8
gate: .skip 8
guard: .skip 8
.global device_events
device_events: .skip 8
