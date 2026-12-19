// x0 payload, x1 ticket, x2 slot, x8 operation
.section .text.user, "ax"
.global client, mux, compiler, client_b, callback, work, loop_test
.equ iterations, 0x2000000
.macro invoke op, slot
    mov x8, #\op
    mov x2, #\slot
    svc #0
.endm
.macro refused
    cbnz x0, bad
    cbnz x1, bad
.endm

client:
    mov x0, #0xcade
    str x0, [sp, #-16]!
    mov x3, #TEST
    invoke 1, 1
a_received:
#if TEST == 0
    ldr x9, [sp]
    add x9, x9, #17
    mvn x9, x9
    cmp x0, x9
    b.ne bad
    cmp x1, #2
    b.ne bad
#else
    cmp x0, #1
    b.ne bad
    cbnz x1, bad
#endif
    invoke 8, 0
bad:
    brk #0
    b bad

mux:
    mov x20, x1
    add x21, x0, #17
    mov x0, x21
    invoke 3, 2               // no target in slot 2, retain the reply right
bad_target:
    refused
    mov x0, x21
    mov x1, x20
    invoke 3, 1               // move A's reply right and receive next request
mux_b:
    cmp x1, #3
    b.ne bad
    mov x19, x1
    stp x0, x19, [sp, #-16]!
    mov x1, x20               // try to use A's old ticket after the move
    invoke 2, 0
old_mux_refused:
    refused
    ldr x0, [sp]
    mov x24, #iterations
work:
    add x0, x0, x24
    subs x24, x24, #1
loop_test:
    b.ne work
    ldp x9, x10, [sp]
    cmp x9, #0xb0
    b.ne bad
    cmp x10, x19
    b.ne bad
    mov x1, x19
    invoke 2, 0
    b bad

compiler:
    cmp x1, #2
    b.ne bad
    mov x19, x1
    mvn x20, x0
    invoke 4, 0               // yield with A's result ready
compiler_ready:
    mov x1, #3                // cannot use B's ticket
    mov x0, x20
    invoke 2, 0
wrong_client_refused:
    refused
    mov x0, x20
    mov x1, x19
    invoke 2, 0
reply_lost:
#if TEST == 2
    refused
    invoke 6, 0
#endif
    b bad

client_b:
    mov x0, #0xb0
    str x0, [sp, #-16]!
    invoke 1, 1
b_received:
    cmp x1, #3
    b.ne bad
    mov x9, #iterations
    add x10, x9, #1
    mul x9, x9, x10
    ldr x10, [sp]
    add x9, x10, x9, lsr #1
    cmp x0, x9
    b.ne bad
    invoke 8, 0
    b bad

callback:
    mov x1, #3                // A's cancel right cannot touch B
    invoke 5, 2
wrong_cancel_refused:
    refused
    mov x1, #2
    invoke 5, 1               // wrong slot
wrong_slot_refused:
    refused
    mov x1, #2
    invoke 5, 2
cancel_lost:
#if TEST == 0
    refused
    invoke 6, 0
#endif
    b bad
