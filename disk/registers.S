// Single MMIO accesses without base writeback for HVF.
.text
.global peek8,peek16,peek32,poke8,poke16,poke32,poke64,barrier
peek8: ldrb w0,[x0]
    ret
peek16: ldrh w0,[x0]
    ret
peek32: ldr w0,[x0]
    ret
poke8: strb w1,[x0]
    ret
poke16: strh w1,[x0]
    ret
poke32: str w1,[x0]
    ret
poke64: str x1,[x0]
    ret
barrier: dsb sy
    ret
