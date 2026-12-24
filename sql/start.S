// The normal ELF entry owns the actor's budget and notification endpoint.
// Its large private extension is already resident at boot.
.text
.global actor
actor:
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
    br x9
.section .rodata
.asciz "engine-sha256:" ENGINE_ID
