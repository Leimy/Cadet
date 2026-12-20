// Fixed windows within policy/map.ld's 176-page QEMU virt image.
#define CODE_BASE  0x400a1000
#define DATA_BASE  0x40100000
#define WINDOW     0x8000
#define FILE_BASE  0x40110000
#define FILE_LIMIT 0x10000
#define STACK_BASE 0x40120000
#define STACK_SIZE 0x4000

// The two actor roots use the same virtual ABI. The loader writes the
// supervisor's distinct physical pages via these temporary aliases.
#define ROUTER_CODE  0x400b1000UL
#define ROUTER_DATA  0x400b9000UL
#define ROUTER_STACK 0x400c1000UL
#define ROUTER_LOAD  0x80000000UL
