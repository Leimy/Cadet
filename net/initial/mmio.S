// Single-register EL0 device accesses, also usable under HVF.
.text
.macro input name, op
.global \name
\name:
    \op w0,[x0]
    ret
.endm
input read_byte,ldrb
input read_word,ldr
.macro output name, op, reg
.global \name
\name:
    \op \reg,[x0]
    ret
.endm
output write_half,strh,w1
output write_word,str,w1
output write_double,str,x1
.global barrier
barrier:
    dsb sy
    ret
