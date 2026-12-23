/* Fixed QEMU virt image. The first 30 pages follow mux/map.ld. */
ENTRY(_start)
SECTIONS {
    . = 0x40080000;
    .kernel : {
        KEEP(*(.text.boot))
        *dispatch.o(.text.idle) /* use the alignment gap before VBAR */
        *(.text.vectors)
        *entry.o(.text .text.* .rodata*)
        *enable.o(.text .text.* .rodata*)
        *pages.o(.text* .rodata*) *mapping.o(.text* .rodata*)
        *receipt.o(.text* .rodata*) *dispatch.o(.text* .rodata*)
        *domain.o(.text* .rodata*) *service.o(.text* .rodata*)
        *claims.o(.text* .rodata*)
        *credit.o(.text* .rodata*) *fuel.o(.text* .rodata*)
    }
    ASSERT(. <= _start + 12288, "kernel text overflow")
    . = _start + 12288;
    .user : { *(.text.user .sponsor.user) *supervisor.o(.text* .rodata*) *loader.o(.text* .rodata*) *transport.o(.text* .rodata*) }
    ASSERT(SIZEOF(.user) <= 4096, "EL0 text overflow")
    . = _start + 16384;
    .port : { *(.data.port .data.grants) }
    ASSERT(. <= _start + 20480, "kernel data overflow")
    . = _start + 20480;
    .stack (NOLOAD) : { . += 16384; stack_top = .; }
    PROVIDE(vm_frame = stack_top - 4096);
    .stacks (NOLOAD) : { *(.bss.stacks) }
    .tables (NOLOAD) : {
        tables = .; . += 61440; uart_l2 = .; . += 4096;
        vm_tables = .; . += 12288;
    }
    ASSERT(vm_tables == _start + 30*4096, "bad table offset")
    .dispatcher : { *scheduler.o(.text.scheduler) *scheduler.o(.text* .rodata*) }
    ASSERT(SIZEOF(.dispatcher) <= 4096 && ADDR(.dispatcher) == 0x400a1000, "bad EL0 dispatcher page")
    /* Optional board setup executes before the MMU comes on. */
    .board ALIGN(4096) : { *bootmap.o(.text* .rodata*) *platform.o(.text.bootmap) *platform.o(.text* .rodata*) *lease.o(.text* .rodata*) }
    .issuer ALIGN(4096) : { issuer_text = .; *bootstrap.o(.text* .rodata*) }
    ASSERT(SIZEOF(.issuer) <= 4096, "issuer extension overflow")
    .runtime ALIGN(4096) : { runtime_text = .; *allowance.o(.text* .rodata*) }
    ASSERT(SIZEOF(.runtime) <= 4096, "EL0 system service overflow")
    .vmtext : { *(.text* .rodata* .eh_frame*) }
    ASSERT(. <= _start + 128*4096, "policy code overflow")
    . = _start + 128*4096;
    .vmdata : { *(.data* .sdata* .got*) }
    .vmbss (NOLOAD) : { *(.bss* .sbss*) *(COMMON) }
    ASSERT(. <= _start + 160*4096, "policy data overflow")
    .vmstack (NOLOAD) : { . = ALIGN(16); . += 65536; vm_top = .; }
    /* Only the guarded guest uses the seventh root and private stack. */
    .recovery (_start + 176*4096) (NOLOAD) : {
        recovery_tables = .;
        . += DEFINED(guarded_image) ? 4*4096 : 0;
        recovery_top = .;
    }
    .replacement (NOLOAD) : {
        replacement_tables = .;
        . += DEFINED(external_image) ? 4*4096 : 0;
        replacement_top = .;
    }
    /* The native guest maps the context pool into every privileged root.
       After five pages come 42 table triples, 23 loader stacks and 23 images, plus the backup roots and banks. */
    .contexts 0x40140000 (NOLOAD) : { *(.keel.contexts) }
    ASSERT(SIZEOF(.contexts) <= 20480, "context pool overflow")
    .smp 0x40600000 (NOLOAD) : { *(.keel.smp) }
    ASSERT(SIZEOF(.smp) <= 65536, "overlapping EL1 stacks")
    image_size = DEFINED(board_end) ? board_end - _start :
                 SIZEOF(.contexts) ? 0x404a0000 - _start : replacement_top - _start;
}
