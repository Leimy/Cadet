#include "../kernel/layout.h"
ENTRY(_start)
PHDRS {
    code PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    . = CODE_BASE;
    .text : { *(.text .text.*) *(.rodata .rodata.*) } :code
    ASSERT(. <= CODE_BASE + WINDOW, "actor text overflow")
    . = DATA_BASE;
    .data : { BYTE(0) *(.data .data.*) } :data
    .bss (NOLOAD) : { *(.bss .bss.*) *(COMMON) } :data
    ASSERT(. <= DATA_BASE + WINDOW, "actor data overflow")
}
