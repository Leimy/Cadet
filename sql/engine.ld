ENTRY(sql_main)
PHDRS {
    code PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    . = 0x40800000;
    .text : { KEEP(*(.text.main_entry)) *(.text .text.*) } :code
    .rodata : { *(.rodata .rodata.*) } :code
    ASSERT(sql_main == 0x40800000 && . <= 0x40a00000, "bad actor code window")
    . = 0x40a00000;
    .data : { *(.data .data.* .got .got.*) } :data
    .bss (NOLOAD) : { *(.bss .bss.*) *(COMMON) } :data
    ASSERT(. <= 0x40bc0000, "actor stack needs 256 KiB")
    /DISCARD/ : { *(.comment .note* .eh_frame*) }
}
