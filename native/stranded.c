// Fixture for outage.img. A real clerk marks one syscall for the vCPU
// fault injector. Its private data and stack must survive the rollback.
#include "actor.h"
#include "../kernel/ipc.h"

static volatile long data;
static unsigned long now(void) {
    unsigned long t;
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(t));
    return t;
}
static long marked(long op,long arg,long mode) {
    register long x0 asm("x0")=arg,x1 asm("x1")=RATE,x2 asm("x2")=0xcade;
    register long x3 asm("x3")=mode,x8 asm("x8")=op;
    asm volatile("svc #0" : "+r"(x0) : "r"(x1),"r"(x2),"r"(x3),"r"(x8) : "memory");
    return x0;
}
long actor(const Startup *s) {
    if (data) __builtin_trap();
    long units=cadet_get(s->work,UNITS);
    volatile long local=units+23;
    data=units+19;
    unsigned long start=now();
    if (units!=6) while (now()-start<s->frequency*25/1000) {}
    // These uncommitted mutations must occur exactly once along the
    // winning path. Rolling back only the PC would apply them twice.
    data++;
    local++;
    if (units==8) {
        long value=units*cadet_get(s->work,RATE);
        marked(K_REPLY,value,units);
        __builtin_trap();
    }
    long rate=marked(K_READ,s->work,units);
    while (now()-start<s->frequency*170/1000) {}
    if (local!=units+24 || data!=units+20) __builtin_trap();
    return units*rate;
}
