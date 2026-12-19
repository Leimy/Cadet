.section .text.user, "ax"
.global request, record
request:
    mov x8, #12
    svc #0
    ret
record:
    mov x8, #14
    svc #0
    brk #0
