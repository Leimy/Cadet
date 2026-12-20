// Trusted EL0 dispatch, validation and recovery. A separately loaded service
// can select the next local clerk, migration target and duration.
#include "port.h"
#include "schedule.h"

static void assign(Plan *p,word cpu) {
    __atomic_store_n(&p->turn,cpu,__ATOMIC_RELEASE);
}

// Called by the serial service before posting the image. A group starts
// together, in rotating order. Ordinary calls retain their full grant.
void place(word i,word cursor,word hz,word deferred,word conditional) {
    Plan *p=&plans[i];
    p->count=0;
    p->conditional=conditional;
    p->first=cursor%CORES;
    p->quantum=deferred ? hz/100 : ~0UL; // 10 ms turns
    assign(p,deferred ? HELD_BACK : p->first);
}
void release_group(void) {
    for (word i=0;i<LIVE_SLOTS;i++) {
        Plan *p=&plans[i];
        if (__atomic_load_n(&p->turn,__ATOMIC_ACQUIRE)==HELD_BACK)
            assign(p,p->first);
    }
}

// One decision at a time across CPUs. The installed policy has no mappings
// of the dispatcher, clerk data, trace or serial device.
static word choose(word service,word mask,word pos,word limit) {
    word token=invoke(K_PEEK,service,0);
    register word x0 asm("x0")=service,x1 asm("x1")=token;
    register word x2 asm("x2")=mask,x3 asm("x3")=pos,x4 asm("x4")=limit,x8 asm("x8")=K_CALL;
    asm volatile("svc #0" : "+r"(x0),"+r"(x1),"+r"(x2) :
                 "r"(x3),"r"(x4),"r"(x8) : "memory");
    return x0==K_PAUSED ? x1 : 0;
}

static void run(word cpu,word *cursor) {
    word mask=0;
    for (word j=0;j<LIVE_SLOTS;j++)
        if (__atomic_load_n(&plans[j].turn,__ATOMIC_ACQUIRE)==cpu && invoke(K_PEEK,j,0))
            mask|=1UL<<j;
    if (!mask || !acquire()) return;

    // Rescue policy also covers the interval before first installation.
    word i=*cursor;
    while (!(mask&(1UL<<i))) i=(i+1)%LIVE_SLOTS;
    word next=(cpu+1)%CORES,quantum=plans[i].quantum,issuer=0;
    // The failed call never reserved a turn. Offer the same mask and
    // cursor once to the standby, then use resident dispatch if needed.
    while (state->current && !plans[i].conditional) {
        word service=state->current;
        word n=service-LIVE_SLOTS;
        word answer=choose(service,mask,cpu|(*cursor<<8),state->service[n].limit);
        state->service[n].calls++;
        word slot=answer&255,target=(answer>>8)&255,ms=answer>>16;
        if (slot<LIVE_SLOTS && (mask&(1UL<<slot)) && target<CORES && ms>=10 && ms<=250) {
            i=slot;
            next=target;
            quantum=ms*state->hz/1000;
            issuer=state->service[n].id;
            break;
        }
        word at;
        asm volatile("isb; mrs %0,cntvct_el0":"=r"(at));
        state->service[n].failed_at=at;
        state->current=state->backup;
        state->backup=0;
        state->service[n].successor=state->current ? state->service[state->current-LIVE_SLOTS].id : 0;
    }
    Plan *p=&plans[i];
    word token=invoke(K_PEEK,i,0),expected=cpu;
    if (!token || !__atomic_compare_exchange_n(&p->turn,&expected,RUNNING,0,
                                               __ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE)) {
        unlock();
        return;
    }
    *cursor=(i+1)%LIVE_SLOTS;
    unlock(); // a committed turn survives a subsequent policy switch
    register word x0 asm("x0")=i,x1 asm("x1")=token,x2 asm("x2")=quantum;
    register word x8 asm("x8")=K_RUN;
    asm volatile("svc #0" : "+r"(x0),"+r"(x1),"+r"(x2) : "r"(x8) : "memory");
    if (x0==K_MISSED) { assign(p,cpu); return; }
    if (p->count>=MAX_SLICES) __builtin_trap();
    p->log[p->count++]=(Slice){cpu,x1,x2,issuer};
    assign(p,x0==K_PAUSED ? next : LOG_READY);
}

void scheduler(word cpu) {
    word cursor=0;
    for (;;) {
        run(cpu,&cursor);
        for (word i=0;i<CONTEXTS;i++) invoke(K_LOAD,i,0);
        invoke(K_PUMP,0,0);
    }
}
