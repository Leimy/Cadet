// Fixed windows within policy/map.ld's 176-page QEMU virt image.
#define CODE_BASE  0x400a1000
#define DATA_BASE  0x40100000
#define WINDOW     0x8000
#define FILE_BASE  0x40110000
#define FILE_LIMIT 0x10000
#define STACK_BASE 0x40120000
#define STACK_SIZE 0x4000

// The second context maps these distinct physical pages at the same ABI addresses.
#define ALT_CODE  0x400b1000UL
#define ALT_DATA  0x400b9000UL
#define ALT_STACK 0x400c1000UL
#define SERIAL_PAGE 0x400d0000
#define SCHED_STACKS 0x400e0000
