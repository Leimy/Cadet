#define mux_start duplex_start
#define mux_dispatch port_dispatch
#include "../mux/entry.S"

// Separate cache lines for the contested outcome and each direction of IPC.
// The port reuses a single bounded call cell. Only the outcome has two writers.
.section .data.port, "aw"
.balign 128
outcome: .quad 0                    // generation << 2 | pending/cancel/reply
.balign 128
request: .zero 64                   // data, grant, release generation, start tick
.balign 128
report:  .zero 64                   // prepared, done, cost, data, won, retries
.balign 128
remote_frame: .zero 272

.section .text.port, "ax"
// x0 expected pending word, x1 proposed terminal word, x2 aligned cell.
// x0 observed decision, x4 exclusive retries, x5 whether we committed.
// No CPU waits for its peer between the exclusive load and store.
claim:
    mov x4, #0
    mov x5, #0
1:  ldaxr x6, [x2]
    cmp x6, x0
    b.ne 2f
    stlxr w3, x1, [x2]
    cbz w3, 3f
    add x4, x4, #1
    b 1b
2:  clrex
    mov x0, x6
    ret
3:  mov x0, x1
    mov x5, #1
    ret

port_dispatch:
    stp x19, x30, [sp, #-32]!
    stp x20, x21, [sp, #16]
    mov x19, x2
    bl duplex_dispatch
    ldr x4, [x19, #(STATS+120)]
    cbz x4, port_return
    cmp x4, #1
    b.eq activate
    cmp x4, #2
    b.eq submit
    cmp x4, #3
    b.ne failed
    b cancel
activate:
    dsb sy
    mov x0, #3
    movk x0, #0xc400, lsl #16      // PSCI CPU_ON
    mov x1, #1
    adr x2, secondary
    mov x3, xzr
    hvc #0
    cbnz x0, failed
    b port_return
submit:
    add x9, x19, #STATS
    ldr x20, [x9]
    ldp x3, x4, [x9, #8]
    adr x6, request
    stp x3, x4, [x6]
    adr x2, outcome
    lsl x0, x20, #2
    stlr x0, [x2]
    b port_return

// CPU 0 is running the cancellation callback. The test barrier places
// the contenders immediately before their commit, after CPU 1's reply SVC.
cancel:
    ldr x20, [x19, #STATS]
    adr x21, report
1:  ldar x3, [x21]
    cmp x3, x20
    b.ne 1b
    adr x9, request
    mrs x3, cntfrq_el0
    lsr x3, x3, #15
    isb
    mrs x4, cntvct_el0
    add x4, x4, x3
    str x4, [x9, #24]
    add x9, x9, #16
    stlr x20, [x9]
    adr x2, outcome
    lsl x0, x20, #2
    orr x1, x0, #1
    and x3, x20, #3
    cmp x3, #2
    b.ne 3f
2:  ldar x6, [x2]                  // force reply-first control
    cmp x6, x0
    b.eq 2b
    tbz x20, #2, 3f
    // Generation 6 mod 8: the stop report is already visible when we try.
    add x9, x21, #8
5:  ldar x6, [x9]
    cmp x6, x20
    b.ne 5b
3:  mrs x6, cntvct_el0
    cmp x6, x4
    b.lo 3b
    bl claim
    mov x7, x0
    adr x9, request + 32
    stlr x20, [x9]                    // CPU 0 has attempted its claim
    add x9, x21, #8
4:  ldar x6, [x9]                  // never refund before final stop report
    cmp x6, x20
    b.ne 4b
    ldp x2, x3, [x21, #16]
    ldp x10, x11, [x21, #32]
    add x10, x10, x5
    cmp x10, #1                    // exactly one successful exclusive store
    b.ne failed
    lsr x10, x7, #2
    cmp x10, x20
    b.ne failed
    and x1, x7, #3
    add x4, x4, x11
    ldr x10, [x19, #(STATS+104)]
    add x10, x10, x4
    str x10, [x19, #(STATS+104)]
    ldr x10, [x19, #(STATS+112)]
    add x10, x10, #1
    str x10, [x19, #(STATS+112)]
    mov x0, x6
    mov x4, x19
    bl duplex_complete
port_return:
    ldp x20, x21, [sp, #16]
    ldp x19, x30, [sp], #32
    ret
secondary:
    msr daifset, #15
    adr x0, secondary_vectors
    msr vbar_el1, x0
    msr cpacr_el1, xzr
    mov x0, #0x080c0000           // CPU 1 redistributor
    ldr w1, [x0, #0x14]
    bic w1, w1, #2
    str w1, [x0, #0x14]
1:  ldr w1, [x0, #0x14]
    tbnz w1, #2, 1b
    add x0, x0, #0x10, lsl #12
    mov w1, #2
    orr w1, w1, #(1 << 27)
    str w1, [x0, #0x80]
    str w1, [x0, #0x100]
    dsb sy
    mov x1, #1
    msr icc_sre_el1, x1
    isb
    mov x2, #255
    msr icc_pmr_el1, x2
    msr icc_ctlr_el1, xzr
    msr icc_igrpen1_el1, x1
    adr x0, tables
    add x0, x0, #12, lsl #12
    movk x0, #5, lsl #48
    msr ttbr0_el1, x0
    mov x0, #0xff
    msr mair_el1, x0
    ldr x0, =0x180993519
    msr tcr_el1, x0
    isb
    tlbi vmalle1
    dsb sy
    isb
    mrs x0, sctlr_el1
    orr x0, x0, #1
    orr x0, x0, #4
    orr x0, x0, #4096
    msr sctlr_el1, x0
    isb
    // CPU 1 owns the lower 8 KiB of the kernel stack, a private save
    // frame and the W4 address space. No CPU 0 frame is used here.
    adr x0, stack_top
    sub sp, x0, #8192
    adr x0, remote_frame
    adr x1, worker_b_top
    str x1, [x0, #248]
    adr x1, service
    mov x2, #0x340
    stp x1, x2, [x0, #256]
    mov x19, #0
wait_request:
    add x19, x19, #1
    adr x2, outcome
    lsl x3, x19, #2
1:  ldar x4, [x2]
    cmp x4, x3
    b.ne 1b
    adr x20, request
    mov x0, x19
    ldr x1, [x20, #8]
    bl server_admit
    cmp x0, #1
    b.ne failed
    adr x0, remote_frame
    ldp x1, x2, [x20]
    stp x1, x19, [x0]
    msr cntv_tval_el0, x2
    mov x1, #1
    msr cntv_ctl_el0, x1
    isb
    mov sp, x0
    ldp x0, x1, [sp, #256]
    msr elr_el1, x0
    msr spsr_el1, x1
    ldp x30, x0, [sp, #240]
    msr sp_el0, x0
    mrs x0, cntvct_el0
    adr x1, start_tick
    str x0, [x1]
    pairs ldp
    add sp, sp, #FRAME
    eret

server_reply:
    sub sp, sp, #FRAME
    pairs stp
    mrs x0, sp_el0
    stp x30, x0, [sp, #240]
    mrs x0, elr_el1
    mrs x1, spsr_el1
    stp x0, x1, [sp, #256]
    isb
    mrs x1, cntvct_el0
    msr cntv_ctl_el0, xzr
    mrs x0, esr_el1
    mov x2, #0x56000000
    cmp x0, x2
    b.ne failed
    cmp x8, #2
    b.ne failed
    ldp x22, x19, [sp]               // payload and generation
    adr x0, stack_top
    sub sp, x0, #8192
    adr x0, start_tick
    ldr x0, [x0]
    sub x1, x1, x0
    mov x0, x19
    bl server_stop
    cmn x0, #1
    b.eq failed
    adr x20, report
    stp x0, x22, [x20, #16]
    stlr x19, [x20]
    adr x9, request
    add x9, x9, #16
1:  ldar x6, [x9]
    cmp x6, x19
    b.ne 1b
    ldr x4, [x9, #8]
    adr x2, outcome
    lsl x0, x19, #2
    orr x1, x0, #2
    and x3, x19, #3
    cmp x3, #1
    b.ne 3f
2:  ldar x6, [x2]                    // force cancellation-first control
    cmp x6, x0
    b.eq 2b
3:  mrs x6, cntvct_el0
    cmp x6, x4
    b.lo 3b
    bl claim
    and x6, x0, #3
    sub x6, x6, #1
    cmp x6, x5                        // win iff terminal tag is reply
    b.ne failed
    // Generation 2 mod 8: hold back the report until cancel has lost.
    and x6, x19, #7
    cmp x6, #2
    b.ne 5f
    adr x9, request + 32
4:  ldar x6, [x9]
    cmp x6, x19
    b.ne 4b
5:  stp x5, x4, [x20, #32]
    add x9, x20, #8
    stlr x19, [x9]
    b wait_request

.section .data.port, "aw"
.balign 8
start_tick: .quad 0
.section .text.vectors, "ax"
.balign 2048
secondary_vectors:
    .rept 8
    b failed
    .balign 128
    .endr
    b server_reply
    .balign 128
    b failed                          // slice overrun is a test failure
