// Linux arm64 Image header for direct boot by VZ and QEMU virt.
// The image runs at EL1, with one CPU, no MMU and no interrupts.
.section .text.boot, "ax"
.global _start, __gnat_last_chance_handler
_start:
    b boot
    nop
    .quad 0x80000            // offset from 2 MiB aligned base
    .quad image_size         // includes stack space
    .quad 2                  // little-endian, 4 KiB pages
    .quad 0, 0, 0
    .ascii "ARM\x64"
    .word 0
boot:
    msr daifset, #15
    adr x1, stack_top
    mov sp, x1
    mrs x1, CurrentEL
    cmp x1, #4
    b.ne failed
    msr cpacr_el1, xzr       // trap EL1 FP/SIMD use
    isb
    ldr x19, =0x7ff800000000cafe
    ldr x20, =REPETITIONS
again:
    mov x0, x19
    bl _ada_exercise
    cmp x0, x19
    b.ne failed
    subs x20, x20, #1
    b.ne again
    ldr x0, =0x84000008      // PSCI SYSTEM_OFF via HVC, only on success
    hvc #0
__gnat_last_chance_handler:
failed:
    wfe
    b failed
