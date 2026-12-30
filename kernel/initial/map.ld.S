#include "../layout.h"
#ifdef APPLE_VZ
#define PA(x) (x + 0x30000000)
#else
#define PA(x) x
#endif
ENTRY(_start)
SECTIONS {
    . = PA(0x40080000);
    .kernel : { *(.text.boot) *(.text.vectors) *(.text .text.*) *(.rodata .rodata.*) }
#ifdef APPLE_VZ
#ifdef KEEL_WARM
    ASSERT(. <= 0x70086000, "kernel overlaps handoff page")
    .handoff 0x70086000 : { KEEP(*(.handoff)) KEEP(*(.handoff.policy)) }
#endif
    ASSERT(. <= 0x70087000, "kernel overlaps supervisor table")
    .supervisor 0x70087000 : { KEEP(*(.supervisor)) }
#endif
    ASSERT(. <= PA(0x40088000), "kernel text exceeds RX pages")
    . = PA(0x40088000);
    .data : { *(.data .data.*) }
    .bss (NOLOAD) : {
        . = ALIGN(16);
        bss_start = .;
        *(.bss .bss.*) *(COMMON)
        . = ALIGN(16);
        bss_end = .;
        . += 16384;
        stack_top = .;
    }
    ASSERT(. <= PA(0x400a0000), "kernel state exceeds RW pages")
    image_size = . - _start;
    /* See Regions.Descriptor. The data alias is inaccessible from EL0. */
#ifdef APPLE_VZ
    device_enable = 0x400e0108;
#else
    device_enable = 0x400e0104; /* EL1-only distributor page */
#endif
    boot_grant = PA(0x400a0000);
    initial_tables = PA(0x40600000); /* 48 x 12 KiB */
    first_backing = PA(0x40220000);
    data_template = 0x400f0000;
    ASSERT(CODE_BASE == 0x400a1000 && DATA_BASE == 0x40100000 &&
           STACK_BASE == 0x40120000 && STACK_SIZE == 0x4000 &&
           WINDOW == 0x8000 && SERIAL_PAGE == 0x400d0000, "native windows changed")
}
