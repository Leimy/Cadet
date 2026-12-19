// All three images have identical EL1 code. Only these EL0 choices vary.
.section .text.user, "ax"
.global client_a, client_b, mux, supervisor, job, cleanup_busy, recovery_busy
.macro call cap
    mov x8, #1
    mov x3, \cap
    svc #0
.endm
.macro reply
    mov x8, #2
    svc #0
.endm

// A alternates two grants for the same endpoint, claims to be B in X2,
// and repeats old cancellations, including while a newer request is active.
client_a:
    mov x19, #64
    mov x20, #0
    mov x21, #0
    mov x22, #0
    mov x0, #1
    call #3                     // no grant
    cbnz x0, bad
a_next:
    and x23, x19, #1
    add x23, x23, #1
    mov x0, #1                  // admit
    mov x1, #0
    mov x2, #2
    call x23
    cbz x0, refused
    add x20, x20, #1
    mov x24, x1
#ifdef HOLD
    b report                    // disappear with an admission still held
#else
    nop
#endif
    mov x0, #3
    mov x1, x22
    call x23
    cbnz x0, bad
    mov x22, x24
    mov x0, #3                  // cancel current ticket
    mov x1, x22
    call x23
    cbz x0, bad
    b replay
refused:
    add x21, x21, #1
replay:
    mov x0, #3
    mov x1, x22
    call x23
    cbnz x0, bad
    subs x19, x19, #1
    b.ne a_next
    b report

// B completes three normal requests, needs a recovery, then works again.
client_b:
    mov x0, #3                  // ticket 1 belongs to A, possibly still live
    mov x1, #1
    mov x2, #1
    call #1
    cbnz x0, bad
    mov x19, #5
    mov x20, #0
    mov x21, #0
b_next:
    mov x0, #1
    mov x1, #0
    call #1
    cbz x0, b_denied
    add x20, x20, #1
    cmp x19, #2
    mov x0, #2                  // normal completion returns the reservation
    cinc x0, x0, eq             // fourth request is canceled
    call #1
    cbz x0, bad
    b b_done
b_denied:
    add x21, x21, #1
b_done:
    subs x19, x19, #1
    b.ne b_next
report:
    mov x0, x20
    mov x1, x21
    mov x8, #3
    svc #0
bad:
    brk #0
    b bad

// The mux keeps one ticket per badge. Two slots for one principal
// share a record. X2 is supplied by EL1 on each incoming call.
mux:
    mov x23, #0
    stp xzr, xzr, [sp, #-16]!
mux_next:
    sub x26, x2, #1
    add x26, sp, x26, lsl #3
    ldr x24, [x26]
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x4
    cmp x19, #1
    b.ne close
    cbnz x24, reject
    adds x23, x23, #1
    b.cs bad
    mov x1, x23
    call #1
    cbz x0, reject
    mov x24, x23
    str x24, [x26]
    mov x1, x24
    b respond
close:
    cbz x24, reject
    cmp x24, x20
    b.ne reject
    cmp x19, #2
    b.eq settle
    cmp x19, #3
    b.ne reject
    mov x0, #1                  // caller-funded cleanup, scripted overrun
    mov x5, #200
    udiv x4, x22, x5
    call #2
    cbnz x0, bad
settle:
    mov x0, x19
    mov x1, x20
    call #1
    cbz x0, bad
    str xzr, [x26]
    b respond
reject:
    mov x0, #0
    mov x1, #0
respond:
    reply
    b mux_next

// The supervisor's SPARK book lives on its private stack. X19..22
// survive policy_step, as required by the AArch64 calling convention.
.macro decide operation
    mov x0, sp
    mov x1, x21
    mov x2, \operation
    mov x3, x20
    add x4, sp, #56
    bl policy_step
    ldr x0, [sp, #56]
.endm
supervisor:
    sub sp, sp, #64
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x4
    mov x0, sp
#ifdef POOLED
    mov x1, #1
#else
    mov x1, #0
#endif
    bl policy_init
    mov x4, x22                 // probe a one-second grant against 20 ms
    call #1
    cbnz x0, bad                // refusal must leave the fund untouched
    b consider
supervisor_next:
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x4
consider:
    decide x19
    cbz x0, answer
    cmp x19, #3
    b.ne answer
    decide #3                   // same quarantine cannot launch a second job
    cbnz x0, bad
    mov x0, #2
    mov x1, x20
    mov x5, #200
    udiv x4, x22, x5            // request one 5 ms maintenance grant
    call #1
    cmp x0, #0
    mov x19, #4
    cinc x19, x19, eq           // timed out => leave the record quarantined
    decide x19
    cbz x0, bad
answer:
    mov x1, x20
    reply
    b supervisor_next

// Each job starts at this PC with a fresh SP. Two simulated resource
// records in its private page persist across activations, one per badge.
job:
    sub x9, sp, #32
    cmp x0, #1
    b.ne repair
    str x1, [x9, x2, lsl #3]
cleanup_busy:
    add x10, x10, #1
    b cleanup_busy
repair:
    ldr x10, [x9, x2, lsl #3]
    cmp x10, x1
    b.ne bad
#ifdef STUCK
    cmp x2, #1
#else
    cmp x2, #0
#endif
    b.eq recovery_busy
    str xzr, [x9, x2, lsl #3]
    ldr x10, [x9, x2, lsl #3]
    cbnz x10, bad
    mov x0, #1
    reply
    b bad
recovery_busy:
    add x10, x10, #1
    b recovery_busy
