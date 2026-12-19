ENTRY(_start)
SECTIONS {
  . = 0x40080000;
  .kernel : {
    KEEP(*(.text.boot)) *(.text.vectors)
    *entry.o(.text* .rodata*) *port.o(.text* .rodata*) *lease.o(.text* .rodata*)
  }
  ASSERT(. <= _start + 4*4096, "kernel overflow")
  . = _start + 4*4096;
  .port : { *port.o(.data* .bss* COMMON) }
  ASSERT(. <= _start + 5*4096, "port overflow")
  .tables (_start + 5*4096) (NOLOAD) : {
    cpu_tables = .; . += 5*4096;
    streams = .; . += 4096;
    events = .; . += 4096;
    dma_tables = .; . += 3*4096;
    sentinel = .; . += 4096;
    . += 8192; stack_top = .;
  }
  . = _start + 20*4096;
  .driver : { *driver.o(.text* .rodata*) }
  ASSERT(. <= _start + 24*4096, "EL0 code overflow")
  . = _start + 24*4096;
  .user : { *driver.o(.data* .bss* COMMON) }
  ASSERT(. <= _start + 25*4096, "EL0 data overflow")
  .dma (_start + 26*4096) (NOLOAD) : {
    user_top = .; pool = .; . += 8*4096;
  }
  .ip : { *packet.o(.text* .rodata*) }
  ASSERT(. <= _start + 38*4096, "stack actor code overflow")
  .ip_stack (_start + 38*4096) (NOLOAD) : {
    . += 4096; ip_top = .;
    ip_tables = .; . += 5*4096;
    commands = .; . += 4096;
  }
  .unexpected : { *(.data* .bss* COMMON) }
  ASSERT(SIZEOF(.unexpected) == 0, "unassigned actor data")
  image_size = . - _start;
  ASSERT(pool == 0x4009a000 && dma_tables == 0x4008c000 && sentinel == 0x4008f000, "bad DMA layout")
}
