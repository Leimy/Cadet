#include "../policy/guard.S"
.global external_image
.equ external_image, 1
.section .sponsor.user, "ax"
.global failure, recover, acknowledge
failure:
    mov x8, #15
    svc #0
    ret
recover:
    mov x8, #16
    svc #0
    ret
acknowledge:
    mov x8, #17
    svc #0
    brk #0

.section .text.relief, "ax"
// The first word is the sole authoritative offer and installation
// record. CREDIT, ENTRIES and GROSS match the ordinary guard ledger.
.equ GRANTED, 16
.equ FINISHED, 32
.equ PUBLISHED, 40
.equ ACTIVATIONS, 48
.equ ACCEPTED_AT, 56
.equ ORIGINAL, 64
.equ RETURN_A, 72
.equ RETURN_B, 80
.equ CONSUMED, 88
.equ TRIAL_ID, 104
.equ RECEIPTS, 112                   // 64 bytes per contender

// The two canceled callers have verified their refunds and surrendered
// their continuations. Start the maintenance actors in domains 2 and 3.
start_sponsor:
    mov x9, x21
    mov x10, #(FRAME/16)
1:  stp xzr, xzr, [x9], #16
    subs x10, x10, #1
    b.ne 1b
    adr x9, client_b_top
    sub x10, x19, #2
    add x9, x9, x10, lsl #12
    adr x10, sponsor
    stp x9, x10, [x21, #248]
    mov x9, #0x340
    str x9, [x21, #264]
    add x9, x19, #3
    add x10, x19, #5
    stp x19, x9, [x21]
    str x10, [x21, #16]
    b caller

sponsor_trap:
    cmp x19, #2
    b.lo failed
    mrs x9, ttbr0_el1
    lsr x9, x9, #48
    cmp x9, x19
    b.ne failed
    ldr x9, [x22, #STATE]
    cmp x9, #3
    b.ne failed
    adr x26, relief
    sub x10, x19, #2
    add x28, x26, #RECEIPTS
    add x28, x28, x10, lsl #6
    cmp x27, #17
    b.eq acknowledged
    ldar x22, [x26]
    cmp x27, #15
    b.ne claim
    ubfx x0, x22, #32, #32
    b result_to_actor
claim:
    cmp x27, #16
    b.ne failed
    mov x0, x22
    mov x1, x19
    ldp x2, x3, [x21]
    ldr x4, [x21, #16]
    bl claim_proposal
    cbz x0, denied
    // Test gates only. Force two proposals from the identical word.
    str x0, [x28, #8]
    stlr x22, [x28]
#if TRIAL != 3
    eor x10, x19, #1
    sub x10, x10, #2
    add x9, x26, #RECEIPTS
    add x9, x9, x10, lsl #6
1:  ldar x10, [x9]
    cbz x10, 1b
    cmp x10, x22
    b.ne failed
#if TRIAL == 1 || TRIAL == 2
    cmp x19, #(TRIAL+1)
    b.eq attempt
2:  ldar x10, [x26]
    cmp x10, x22
    b.eq 2b
#endif
#else
    // A's supervision right is revoked. Wait for its refusal report.
    add x9, x26, #(RECEIPTS+48)
1:  ldar x10, [x9]
    cbz x10, 1b
#endif
attempt:
    ldaxr x9, [x26]
    cmp x9, x22
    b.ne lost
    stlxr w10, x0, [x26]
    cbnz w10, attempt
    // Stall the winner after publication until the replacement has
    // completed. CPU 0 must need no second message from this CPU.
    add x9, x26, #FINISHED
1:  ldar x10, [x9]
    cbz x10, 1b
    str x10, [x28, #56]
    mov x0, #1
    b result_to_actor
lost:
    clrex
    str x9, [x28, #16]
denied:
    ldr x9, [x28, #24]
    add x9, x9, #1
    str x9, [x28, #24]
    mov x0, #0
result_to_actor:
    str x0, [x21]
    b caller
acknowledged:
    ldp x9, x10, [x21]
    stp x9, x10, [x28, #32]
    add x9, x28, #48
    stlr x19, [x9]
1:  wfe
    b 1b

// Both previous supervisors are retired. No grant can be reused.
publish_failure:
    adr x9, relief
    mov x10, #TRIAL
    str x10, [x9, #TRIAL_ID]
    str x24, [x9, #PUBLISHED]
    ldr x11, [x9]
    str x11, [x9, #240]            // boot balances, before opening this epoch
#if TRIAL == 3
    bic x11, x11, #0x10             // revoke A before advertising failure
#endif
    movk x11, #2, lsl #32
    str x11, [x9, #ORIGINAL]
    stlr x11, [x9]
#ifdef SPACE_STREAM
    mov x0, #'H'
    ldr x1, [x23]
    bl stream_word
    mov x0, #'F'
    lsr x1, x11, #32
    bl stream_word
#endif
1:  ldar x10, [x9]
    cmp x10, x11
    b.eq 1b
    mrs x12, cntvct_el0
    str x12, [x9, #ACCEPTED_AT]
#ifdef SPACE_STREAM
    mov x0, #'I'
    and x1, x10, #0xff
    bl stream_word
#endif
    ubfx x11, x10, #24, #8
    ldr x12, [x23]
    mul x11, x11, x12
    mov x12, #1000
    udiv x11, x11, x12
    stp x11, x11, [x9, #CREDIT]
    ldr x11, [x9, #ACTIVATIONS]
    add x11, x11, #1
    str x11, [x9, #ACTIVATIONS]
    mov x9, x20
    mov x11, #(FRAME/16)
1:  stp xzr, xzr, [x9], #16
    subs x11, x11, #1
    b.ne 1b
    adr x9, replacement_top
    adr x11, replacement_a
    adr x12, replacement_b
    tst x10, #1
    csel x11, x11, x12, eq
    stp x9, x11, [x20, #248]
    mov x9, #0x340
    str x9, [x20, #264]
    b guard_resume

replacement_resume:
    adr x12, replacement_tables
    movk x12, #8, lsl #48
    msr ttbr0_el1, x12
    isb
    adr x13, relief
    b resume_meter

settle_replacement:
    adr x9, relief
    ldp x10, x11, [x9, #CREDIT]
    sub x11, x11, x10
    str x11, [x9, #CONSUMED]
    ldr x11, [x9]
    ubfx x12, x11, #8, #8
    ubfx x13, x11, #16, #8
    ldr x14, [x23]
    mov x15, #1000
    mul x12, x12, x14
    mul x13, x13, x14
    udiv x12, x12, x15
    udiv x13, x13, x15
    tst x11, #1
    add x14, x12, x10
    csel x12, x14, x12, eq
    add x14, x13, x10
    csel x13, x14, x13, ne
    stp x12, x13, [x9, #RETURN_A]
    str xzr, [x9, #CREDIT]
    add x10, x9, #FINISHED
    stlr x24, [x10]
#ifdef SPACE_STREAM
    mov x0, #'R'
    ldr x1, [x9, #CONSUMED]
    bl stream_word
#endif
    // Join only for serial diagnostics, after the domain has recovered.
    add x10, x9, #(RECEIPTS+48)
1:  ldar x11, [x10]
    cbz x11, 1b
    add x10, x10, #64
1:  ldar x11, [x10]
    cbz x11, 1b
#ifdef SPACE_STREAM
    // Fixture only. Recovery and accounting are complete. The bridge
    // acknowledges publication before we send the normal 184-word report.
    mov x10, #0x09000000
1:  ldr w11, [x10, #24]
    tbnz w11, #4, 1b
    ldr w11, [x10]
    cmp w11, #'!'
    b.ne failed
#endif
    b terminal

#ifdef SPACE_STREAM
// CPU 0 only, outside the metered intervals. One tag and 16 hex digits.
// Keep x9..x13 intact for the recovery code. putc uses x10, x14, x15.
stream_word:
    mov x16, x30
    mov x17, x10
    mov x10, #0x09000000
    mov x14, x0
    bl putc
    mov x2, #16
1:  ror x1, x1, #60
    and x14, x1, #15
    cmp x14, #10
    b.lo 2f
    add x14, x14, #39
2:  add x14, x14, #48
    bl putc
    subs x2, x2, #1
    b.ne 1b
    mov x14, #10
    bl putc
    mov x10, x17
    ret x16
#endif
