// The normal ELF entry owns the actor's budget and notification endpoint.
// Its large private extension is already resident at boot.
.text
.global actor
actor:
    ldr x9,=0x40c00000
    mov sp,x9
    ldr x9,=0x40800000
    br x9
.section .rodata
.asciz "engine-sha256:" ENGINE_ID
