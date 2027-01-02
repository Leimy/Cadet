ENTRY(sql_main)
PHDRS {
    code PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    base = DEFINED(third_image) ? 0x41200000 : DEFINED(book_image) ? 0x40e00000 : DEFINED(station_image) ? 0x40a00000 : 0x40800000;
    . = base;
    .text : { KEEP(*(.text.main_entry)) *(.text .text.*) } :code
    .rodata : { *(.rodata .rodata.*) } :code
    ASSERT(sql_main == base && . <= base + 0x200000, "bad actor code window")
    . = base + 0x200000;
    .data : { *(.data .data.* .got .got.*) } :data
    .bss (NOLOAD) : { *(.bss .bss.*) *(COMMON) } :data
    ASSERT(. <= base + 0x3c0000, "actor stack needs 256 KiB")
    /DISCARD/ : { *(.comment .note* .eh_frame*) }
}
