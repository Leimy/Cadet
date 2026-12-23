ENTRY(paint)
PHDRS { program PT_LOAD FLAGS(5); }
SECTIONS {
    . = 0;
    .text : { KEEP(*(.text.paint)) *(.text .text.*) *(.rodata .rodata.*) } :program
    .data : { *(.data* .bss* .got*) }
    ASSERT(SIZEOF(.data) == 0 && . <= 32764, "painter must be read-only and fit 32 KiB")
}
