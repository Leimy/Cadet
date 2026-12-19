/* Match Mapping.Build. The guest may relocate this 120 KiB image at boot. */
ENTRY(_start)
SECTIONS {
    . = 0x40080000;
    .kernel : {
        KEEP(*(.text.boot)) *(.text.vectors) *(.text.check)
        *(.text) *(EXCLUDE_FILE (*-user.o) .text.*)
        *(.rodata .rodata.*)
    }
    ASSERT(. <= _start + 12288, "kernel text overflow")
    . = _start + 12288;
    .user : { *(.text.user) }
    ASSERT(SIZEOF(.user) > 0 && SIZEOF(.user) <= 4096, "bad EL0 text")
    . = _start + 16384;
    .data : { *(.data .data.*) }
    .bss (NOLOAD) : { *(.bss) *(EXCLUDE_FILE (*entry.o) .bss.*) *(COMMON) }
    ASSERT(. <= _start + 20480, "kernel data overflow")
    . = _start + 20480;
    .stack (NOLOAD) : { . += 16384; stack_top = .; }
    .stacks (NOLOAD) : { *(.bss.stacks) }
    ASSERT(parent_top == _start + 40960 && child_top == _start + 45056
           && grandchild_top == _start + 49152 && sibling_top == _start + 53248
           && replacement_top == _start + 57344, "bad EL0 stacks")
    .tables (NOLOAD) : { tables = .; . += 61440; uart_l2 = .; . += 4096; }
    ASSERT(tables == _start + 57344, "bad table offset")
    image_size = . - _start;
}
