.section .text.user, "ax"
.global scenario, fail
scenario:
    mov x0, #MODE
    ret
.macro entry name, number
    .global \name
\name:
    mov x8, #\number
    svc #0
    ret
.endm
entry observe, 1
entry dispatch, 2
entry reply_receive, 3
entry gate_open, 4
entry poll, 5
entry yield_slice, 6
entry withdraw_call, 7
entry finish, 8
entry configure, 9
entry release_waiter, 10
entry call, 11
fail:
    brk #0
    b fail
