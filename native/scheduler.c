// All scheduling decisions and the per-slice audit trail live in EL0.
#include "port.h"
#include "schedule.h"

static void assign(Plan *p,word cpu) {
    __atomic_store_n(&p->turn,cpu,__ATOMIC_RELEASE);
}

// Called by the serial service before posting the image. A group starts
// together, in rotating order. Ordinary calls retain their full grant.
void place(word i,word cursor,word hz,word deferred) {
    Plan *p=&plans[i];
    p->count=0;
    p->first=cursor%CORES;
    p->quantum=deferred ? hz/100 : ~0UL; // 10 ms turns
    assign(p,deferred ? HELD_BACK : p->first);
}
void release_group(void) {
    for (word i=0;i<CONTEXTS;i++) {
        Plan *p=&plans[i];
        if (__atomic_load_n(&p->turn,__ATOMIC_ACQUIRE)==HELD_BACK)
            assign(p,p->first);
    }
}

static int run(word i,word cpu) {
    Plan *p=&plans[i];
    if (__atomic_load_n(&p->turn,__ATOMIC_ACQUIRE)!=cpu) return 0;
    word token=invoke(K_PEEK,i,0);
    if (!token) return 0;
    // Only one scheduler thread per CPU. This turn stays reserved until
    // its log entry is visible to the next CPU or the serial endpoint.
    word expected=cpu;
    if (!__atomic_compare_exchange_n(&p->turn,&expected,RUNNING,0,
                                     __ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE)) return 0;
    register word x0 asm("x0")=i,x1 asm("x1")=token,x2 asm("x2")=p->quantum;
    register word x8 asm("x8")=K_RUN;
    asm volatile("svc #0" : "+r"(x0),"+r"(x1),"+r"(x2) : "r"(x8) : "memory");
    if (x0==K_MISSED) { assign(p,cpu); return 0; }
    if (p->count>=MAX_SLICES) __builtin_trap();
    p->log[p->count++]=(Slice){cpu,x1,x2};
    assign(p,x0==K_PAUSED ? (cpu+1)%CORES : LOG_READY);
    return 1;
}

// Rotate through local ready work, giving every turn a chance. A paused
// clerk moves to the next CPU. Service the device between slices.
void scheduler(word cpu) {
    word cursor=0;
    for (;;) {
        for (word k=0;k<CONTEXTS;k++) {
            word i=cursor;
            cursor=(cursor+1)%CONTEXTS;
            if (run(i,cpu)) break;
        }
        for (word i=0;i<CONTEXTS;i++) invoke(K_LOAD,i,0);
        invoke(K_PUMP,0,0);
    }
}
