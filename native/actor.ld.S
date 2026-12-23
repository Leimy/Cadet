#include "../kernel/layout.h"
ENTRY(_start)
PHDRS {
    code PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}
#ifdef IMAGE_PA
#define LOAD_AT(offset) AT(IMAGE_PA + offset)
#else
#define LOAD_AT(offset)
#endif
SECTIONS {
    . = CODE_BASE;
    .text : LOAD_AT(0) { *(.text .text.*) *(.rodata .rodata.*) } :code
    ASSERT(. <= CODE_BASE + WINDOW, "actor text overflow")
    . = DATA_BASE;
    .data : LOAD_AT(WINDOW) { BYTE(0) *(.data .data.*) } :data
    .bss (NOLOAD) : { *(.bss .bss.*) *(COMMON) } :data
    ASSERT(. <= DATA_BASE + WINDOW, "actor data overflow")
}
