// Boot-time board grants, then the device service in a separate EL0 root.
.section .text.provision,"ax"
.global __wrap_build_pages
__wrap_build_pages:
    // Check the VZ physical window and room for both program slots.
    mov x3,#0x70000000
    sub x3,x1,x3
    cmp x3,#0x1c0,lsl #12
    b.hi __gnat_last_chance_handler
    stp x29,x30,[sp,#-48]!
    stp x0,x1,[sp,#16]
    str x2,[sp,#32]
    bl __real_build_pages
    ldp x0,x1,[sp,#16]
    ldr x2,[sp,#32]
    bl provision
    ldp x29,x30,[sp],#48
    ret
.section .rodata.boot,"a"
.balign 8
.global rounds
rounds: .quad 384*240/2

.section .text.device,"ax"
.global next_call, read8, read16, read32, write8, write16, write32
.global fence_dma, dma_address, server, device_failure
server: b serve
// Reply with success to this ticket. SVC returns with the next pair.
next_call:
    mov x1,x0
    mov x0, #1
    mov x8, #2
    svc #0
    ret
read8: ldrb w0,[x0]
    ret
read16: ldrh w0,[x0]
    ret
read32: ldr w0,[x0]
    ret
write8: strb w1,[x0]
    ret
write16: strh w1,[x0]
    ret
write32: str w1,[x0]
    ret
fence_dma: dmb sy
    ret
dma_address: adr x0,dma
    ret
device_failure: brk #0
    b device_failure
