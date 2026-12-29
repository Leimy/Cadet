// Single MMIO accesses without base writeback for HVF.
.text
.global block_bus_address
block_bus_address:
#ifdef CADET_VOLUME
    ldr x0,=0x7041a000
#elif defined(APPLE_VZ)
    adr x0,block_bus_address
    ldr x1,=0x40e00000
    cmp x0,x1
    ldr x0,=0x70413000
    ldr x1,=0x70418000
    csel x0,x0,x1,lo
#else
    mov x0,#0x200000
#endif
    ret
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
