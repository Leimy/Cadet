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
#ifdef APPLE_VZ
input read_half,ldrh
.global read_double
read_double:
    ldr x0,[x0]
    ret
#endif
.macro output name, op, reg
.global \name
\name:
    \op \reg,[x0]
    ret
.endm
#ifdef APPLE_VZ
output write_byte,strb,w1
#endif
output write_half,strh,w1
output write_word,str,w1
output write_double,str,x1
.global barrier
barrier:
    dsb sy
    ret
