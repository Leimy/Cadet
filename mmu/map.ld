/* Match Pages.Flags. The guest may relocate this 64 KiB image at boot. */
ENTRY(_start)
SECTIONS {
    . = 0x40080000;
    .kernel : {
        KEEP(*(.text.boot)) *(.text.vectors) *(.text.check)
        *(.text) *(EXCLUDE_FILE (*-user.o) .text.*)
        *(.rodata .rodata.*)
    }
    ASSERT(. <= _start + 8192, "kernel text overflow")
    . = _start + 8192;
    .user : { *(.text.user) }
    ASSERT(SIZEOF(.user) > 0 && SIZEOF(.user) <= 4096, "bad EL0 text")
    . = _start + 12288;
    .data : { *(.data .data.*) }
    .bss (NOLOAD) : { *(.bss) *(EXCLUDE_FILE (*entry.o) .bss.*) *(COMMON) }
    ASSERT(. <= _start + 16384, "kernel data overflow")
    . = _start + 16384;
    .stack (NOLOAD) : { . += 16384; stack_top = .; }
    .stacks (NOLOAD) : { *(.bss.stacks) }
    ASSERT(client_top == _start + 36864 && server_top == _start + 40960, "bad EL0 stacks")
    .tables (NOLOAD) : { tables = .; . += 24576; }
    ASSERT(tables == _start + 40960, "bad table offset")
    image_size = . - _start;
}
