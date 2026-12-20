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
#ifndef BAR
#define BAR 0x10000000UL
#endif
#define PROTECTED 0x4008f000UL
#define IOVA 0x200000UL
#ifdef POOL_VA
#define pool ((u8 *)POOL_VA)
#else
extern u8 pool[];
#endif
static inline void barrier(void) { __asm__ volatile("dsb sy" ::: "memory"); }
enum { BIND=1, NOTIFY, REVOKE, LOG, FINISH, FAULT, OFFER, DONE, PAUSE_TEST, RESUME_TEST };
#define HEADER 12u
#define SLOT 0x40100000UL
#define PAUSED 0xffffUL
#define DATA_PAGES 4u
#define STRIDE 4096u
static inline u64 call(u64 op,u64 a,u64 b,u64 c,u64 d) {
    register u64 x0 asm("x0")=a,x1 asm("x1")=b,x2 asm("x2")=c,x3 asm("x3")=d,x8 asm("x8")=op;
    asm volatile("svc #0":"+r"(x0):"r"(x1),"r"(x2),"r"(x3),"r"(x8):"memory");
    return x0;
}
