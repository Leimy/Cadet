// One coalescing event per actor. The actual work stays in EL0 queues.
#include "notify.h"
Notifications notices DATA;
enum { POSTED_EVENT=1, ASLEEP=2 };

static void ring(word target) {
    // Chain simultaneous producers so the receiver acquires every publication.
    __atomic_exchange_n(&notices.bell[target-1].pending,POSTED_EVENT,__ATOMIC_ACQ_REL);
}
static int sleeping(word i) {
    return read_word(&notices.bell[i].pending)==ASLEEP;
}
static int park(word i) {
    word *p=&notices.bell[i].pending;
    // If a post won the race, consume all earlier posts and return to
    // the caller to check its queues. A later post stays latched.
    if (claim(p,0,ASLEEP)) return 1;
    __atomic_exchange_n(p,0,__ATOMIC_ACQ_REL);
    return 0;
}

static void mask_line(int enable) {
    word id=notices.line;
    volatile unsigned *reg=(volatile unsigned *)(notices.distributor+(enable ? 0x100 : 0x180));
    reg[id/32]=1u<<(id%32);
    asm volatile("dsb sy" ::: "memory");
}

// The dispatcher enters with interrupts masked. Open the external
// priority band only here, outside every actor's measured interval.
// The timer bounds the sleep requested by EL0 (e.g. for serial input).
static void idle(word ticks) {
    word id;
    asm volatile("msr icc_pmr_el1,%0; isb"::"r"(255UL):"memory");
    if (ticks) {
        asm volatile("msr cntv_tval_el0,%0; msr cntv_ctl_el0,%1; isb; wfi"
                     ::"r"(ticks),"r"(1UL):"memory");
    }
    asm volatile("mrs %0,icc_iar1_el1; msr cntv_ctl_el0,xzr; isb":"=r"(id)::"memory");
    if (id==notices.line) mask_line(0);
    if (id!=1023) {
        check(id==27 || id==notices.line);
        asm volatile("msr icc_eoir1_el1,%0; isb"::"r"(id):"memory");
    }
    asm volatile("msr icc_pmr_el1,%0; isb"::"r"(0xa0UL):"memory");
    if (id==notices.line) {
        __atomic_add_fetch(&notices.interrupts,1,__ATOMIC_RELAXED);
        ring(notices.owner);
    }
}
