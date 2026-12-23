// Slot 1 is the only installed selector. No device addresses in the client.
.section .text.paint,"ax"
.global paint, pixels, __gnat_last_chance_handler
paint:
    // A call on a different selector must be denied before any draw.
    mov x8,#1
    mov x1,#2
    mov x0,#-1
    svc #0
    cbnz x0,failed
    cbnz x1,failed
    adr x0,paint
    add x0,x0,#7,lsl #12
    ldr w0,[x0,#4092] // last word of the private image holds the palette
    bl render
    mov x0,#0xcafe
    svc #1
__gnat_last_chance_handler:
failed:
    brk #0
    b failed
pixels:
    mov x8,#1
    mov x1,#1
    svc #0
    cmp x0,#1
    b.ne failed
    ret
