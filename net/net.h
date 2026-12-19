#pragma once
typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned int u32;
typedef unsigned long u64;
// Keep MMIO single-register, without base writeback. HVF needs an
// instruction syndrome for each trapped device access.
#define ACCESS(bits, suffix, reg) \
static inline u##bits REG##bits(u64 a) { \
    u##bits x; \
    asm volatile("ldr" suffix " %" reg "0,[%1]" : "=r"(x) : "r"(a) : "memory"); \
    return x; \
} \
static inline void wr##bits(u64 a,u##bits x) { \
    asm volatile("str" suffix " %" reg "0,[%1]" :: "r"(x),"r"(a) : "memory"); \
}
ACCESS(8,"b","w")
ACCESS(16,"h","w")
ACCESS(32,"","w")
ACCESS(64,"","x")
#define BAR 0x10000000UL
#define PROTECTED 0x4008f000UL
#define IOVA 0x200000UL
extern u8 pool[];
static inline void barrier(void) { __asm__ volatile("dsb sy" ::: "memory"); }
enum { BIND=1, NOTIFY, REVOKE, LOG, FINISH, FAULT };
int answer(const u8 *rx, unsigned n, u8 *tx);
