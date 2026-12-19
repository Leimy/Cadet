// Standalone tests only. The fault checker is never linked into the IPC images.
.section .text.user, "ax"
.global client, server, rounds
client:
    mov x4, #0x11
    str x4, [sp, #-16]!
#if TEST == 1
    adr x5, rendezvous__state
fault:
    ldr x4, [x5]              // user read of kernel data
#elif TEST == 2
    adr x5, tables
fault:
    str xzr, [x5]             // user write to page tables
#elif TEST == 3
    adr x5, client
fault:
    str xzr, [x5]             // user write to code
#else
    mov x8, #1
    mov x1, #1
    mov x0, #5
    svc #0
    cmp x1, #1
    b.ne bad
    adr x5, server_top
    sub x5, x5, #16
#if TEST == 4
fault:
#endif
    ldr x4, [x5]
#if TEST == 0
    cmp x4, #0x22
    b.ne bad
    mov x0, #0xcafe
    svc #1
#endif
#endif
bad:
    brk #0
    b bad
server:
    mov x4, #0x22
    str x4, [sp, #-16]!
#if TEST == 5 || TEST == 0
    adr x5, client_top
    sub x5, x5, #16
#if TEST == 5
fault:
#endif
    ldr x4, [x5]
    cmp x4, #0x11
    b.ne bad
#endif
    mov x8, #2
    svc #0
    b bad
.balign 8
rounds:
    .quad 1

#if TEST != 0
// Unexpected SVC or fault paths cannot cause a successful shutdown.
.section .text.check, "ax"
.global __wrap_ipc_dispatch
__wrap_ipc_dispatch:
    ldr x3, =0x56000000
    cmp x0, x3
    b.eq __real_ipc_dispatch
    ubfx x3, x0, #26, #6
    cmp x3, #0x24             // lower-EL data abort
    b.ne reject
    and x3, x0, #0x7f
#if TEST == 1
    cmp x3, #0x0f             // L3 permission, read
    adr x4, rendezvous__state
#elif TEST == 2
    cmp x3, #0x4f             // L3 permission, write
    adr x4, tables
#elif TEST == 3
    cmp x3, #0x4f
    adr x4, client
#elif TEST == 4
    cmp x3, #0x07             // L3 translation fault on unmapped stack
    adr x4, server_top
    sub x4, x4, #16
#else
    cmp x3, #0x07
    adr x4, client_top
    sub x4, x4, #16
#endif
    b.ne reject
    mrs x3, far_el1
    cmp x3, x4
    b.ne reject
    mrs x3, elr_el1
    adr x4, fault
    cmp x3, x4
    b.ne reject
    mov x3, #1
    str x3, [x2, #544]
    ret
reject:
    b __gnat_last_chance_handler
#endif
