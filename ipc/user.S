// Both EL0 roles use distinct stacks, register sentinels and condition flags.
.section .text.user, "ax"
.global client, server, rounds, denied, received, stale, resumed
.type client, %function
client:
    mov x19, #0xc1
    mov x30, #0xc2
    str x19, [sp, #-16]!
    mov x8, #1
    mov x1, #2                   // no such capability slot
    mov x0, #-1
    svc #0
denied:
    cbnz x1, bad
    cbnz x0, bad
    ldr x20, rounds
    ldr x21, =0x7ff800000000cafe
    mov x22, #0
again:
    add x22, x22, #1
    mov x0, x21
    mov x1, #1                   // call slot 1
    cmp x19, x19                 // Z=1, carried across the entire call
    svc #0
received:
    b.ne bad
    cmp x1, x22
    b.ne bad
    mvn x2, x21
    cmp x0, x2
    b.ne bad
    cmp x19, #0xc1
    b.ne bad
    cmp x30, #0xc2
    b.ne bad
    ldr x3, [sp]
    cmp x3, x19
    b.ne bad
    add x21, x21, #1
    subs x20, x20, #1
    b.ne again
    mov x0, #0xcafe
    svc #1                       // trusted test exit
bad:
    brk #0
    b bad
.size client, .-client

.type server, %function
server:
    mov x19, #0x51
    mov x30, #0x52
    str x19, [sp, #-16]!
    mov x8, #2
    mov x20, #1
process:
    cmp x1, x20
    b.ne bad
    mvn x0, x0                   // reply with all payload bits inverted
    cmp x19, #0                  // Z=0, unlike the client
    svc #0                       // reply and wait for the next request
resumed:
    b.eq bad
    cmp x19, #0x51
    b.ne bad
    cmp x30, #0x52
    b.ne bad
    ldr x3, [sp]
    cmp x3, x19
    b.ne bad
    add x20, x20, #1
    cmp x20, #2
    b.ne process
    mov x21, x0
    mov x22, x1
    mov x1, #1                   // replay ticket 1 while ticket 2 is live
    svc #0
stale:
    cbnz x1, bad
    cbnz x0, bad
    mov x0, x21
    mov x1, x22
    b process
.size server, .-server
.balign 8
rounds:
    .quad REPETITIONS
