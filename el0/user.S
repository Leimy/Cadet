// The probe is deliberately in assembly to observe the raw syscall ABI.
.section .text.user, "ax"
.global user
.type user, %function
user:
    ldr x19, =0x7ff800000000cafe
    ldr x20, =REPETITIONS
    mov x8, #0
    mov x2, #2
    mov x18, #18
    mov x30, #30
    stp x19, x20, [sp, #-16]!
again:
    mov x0, x19
    mov x1, #-1
    svc #0
    cbnz x1, bad
    cmp x0, x19
    b.ne bad
    subs x20, x20, #1
    b.ne again

    mov x8, #0x100000000        // Low 32 bits alias Echo if truncated
    svc #0
    cbnz x0, bad
    cmp x1, #1
    b.ne bad
    mov x3, #0x100000000
    cmp x8, x3
    b.ne bad
    cmp x2, #2
    b.ne bad
    cmp x18, #18
    b.ne bad
    cmp x30, #30
    b.ne bad
    ldp x3, x4, [sp], #16
    cmp x3, x19
    b.ne bad
    ldr x5, =REPETITIONS
    cmp x4, x5
    b.ne bad
    adr x5, user_stack_top
    cmp sp, x5
    b.ne bad
    mov x0, #0xcafe
    svc #1                      // Test harness only, never returns
bad:
    brk #0
    b bad
.size user, .-user
