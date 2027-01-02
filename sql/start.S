// The normal ELF entry owns the actor's budget and notification endpoint.
// Its large private extension is already resident at boot.
.text
.global actor
actor:
#ifdef DESKTOP_ENTRY
    // The two EL0 services share a tiny bootstrap stub, never an image
    // mapping. The issuer supplies ticket 11 only for the third window.
    ldr x10,[x0,#16]
    cmp x10,#11
    b.ne 3f
    ldr x9,=0x41600000
    mov sp,x9
    ldr x9,=0x41200000
    br x9
3:
#endif
#ifdef STATION_BOOK
    ldr x9,=0x41200000
    mov sp,x9
    ldr x9,=0x40e00000
#elif defined(STATION_SPACE)
    ldr x9,=0x40e00000
    mov sp,x9
    ldr x9,=0x40a00000
#else
    ldr x9,=0x40c00000
    mov sp,x9
    ldr x9,=0x40800000
#endif
#ifdef LIVE_DESKTOP
    // Restore the cold data template from this actor's own RX extension.
    // No old SQLite heap or stack survives a warm boot. No calls yet.
    add x10,x9,#0x200,lsl #12
    sub x11,x10,#4,lsl #12
1:  ldp x12,x13,[x11],#16
    stp x12,x13,[x10],#16
    add x14,x9,#0x200,lsl #12
    cmp x11,x14
    b.lo 1b
2:  stp xzr,xzr,[x10],#16
    cmp sp,x10
    b.hi 2b
#endif
    br x9
.section .rodata
.asciz "engine-sha256:" ENGINE_ID
