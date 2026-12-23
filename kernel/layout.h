// Fixed virtual windows for native AArch64 programs.
#define CODE_BASE  0x400a1000
#define DATA_BASE  0x40100000
#define WINDOW     0x8000
#define FILE_BASE  0x40110000
#define FILE_LIMIT 0x10000
#define STACK_BASE 0x40120000
#define STACK_SIZE 0x4000

#define SERIAL_PAGE 0x400d0000
#ifdef KEEL_NOTIFICATIONS
#define SCHED_STACKS 0x40150000
#else
#define SCHED_STACKS 0x400e0000
#endif

// Live image only. Additional translation tables and physical backing
// are reserved by the linker. Executable and loader IDs form pairs.
#define POLICY_PAGE  0x400e4000UL
#define LOADER_STACK 0x400f0000UL
#define FIRST_ROOT   0x40145000UL
#define FIRST_STACK  (FIRST_ROOT + 42*0x3000UL)
#define FIRST_IMAGE  0x40200000UL
#define ACTOR_ID(i) ((i)==0 ? 6UL : (i)==1 ? 4UL : 4UL+2*(i))
#define EXTRA_ROOT(id) (FIRST_ROOT+((id)-7)*0x3000UL)

// A second writable bank for restartable endpoints. Code stays read-only.
#define BANKS        8
#define BANK_ASID(i) (49UL+(i))
#define BANK_ROOT(i) (0x401e0000UL+(i)*0x3000UL)
#define BANK_PA(i)   (0x40440000UL+(i)*(WINDOW+STACK_SIZE))
#define BANK_ALIAS   0x400b0000UL
