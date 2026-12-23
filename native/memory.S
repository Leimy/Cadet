.text
// GNAT emits this for fixed-size, disjoint aggregate assignments.
.global memcpy
memcpy:
    mov x3,x0
    cbz x2,2f
1:  ldrb w4,[x1],#1
    strb w4,[x3],#1
    subs x2,x2,#1
    b.ne 1b
2:  ret

.global memset
memset:
    mov x3,x0
    cbz x2,2f
1:  strb w1,[x3],#1
    subs x2,x2,#1
    b.ne 1b
2:  ret
