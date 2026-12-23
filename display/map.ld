/* Same fixed Keel/IPC layout as mmu/map.ld, then private EL0 images. */
ENTRY(_start)
SECTIONS {
    . = 0x40080000;
    .kernel : {
        KEEP(*(.text.boot)) *(.text.vectors)
        *entry.o(.text*) *enable.o(.text*) *board.o(.text* .rodata*)
        *pages.o(.text* .rodata*) *rendezvous.o(.text* .rodata*)
        *keel-in_place.o(.text* .rodata*)
    }
    ASSERT(. <= _start + 8192, "kernel text overflow")
    . = _start + 8192;
    .boot : { *(.text.provision) *(.rodata.boot) }
    ASSERT(. <= _start + 12288, "board overflow")
    . = _start + 12288;
    .data : { *(.data .data.*) }
    .bss (NOLOAD) : { *(.bss) *(EXCLUDE_FILE (*entry.o) .bss.*) *(COMMON) }
    ASSERT(. <= _start + 16384, "kernel data overflow")
    . = _start + 16384;
    .stack (NOLOAD) : { . += 16384; stack_top = .; }
    .stacks (NOLOAD) : { *(.bss.stacks) }
    ASSERT(client_top == _start + 36864 && server_top == _start + 40960, "bad stacks")
    .tables (NOLOAD) : { tables = .; . += 24576; }
    /* The host installs a position-independent, read-only actor ELF here. */
    client = _start + 65536;
    . = _start + 98304;
    .service : { *(.text .text.*) *(.rodata .rodata.*) }
    ASSERT(. <= _start + 131072, "service overflow")
    . = _start + 131072;
    .dma (NOLOAD) : { dma = .; . += 65536; }
    image_size = . - _start;
}
