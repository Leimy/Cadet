// One coalescing event per actor. The actual work stays in EL0 queues.
#include "notify.h"
Notifications notices DATA;
enum { POSTED_EVENT=1, ASLEEP=2, ROUTED=3 };
enum { ACTIVE_CPU, RESCAN, IN_WAIT };
#define WAKE_SGI 1UL

// The queue owner is selected by EL0. A post before the idle CAS
// prevents sleep. A post after it raises one targeted interrupt. An
// old interrupt can cause another scan but cannot grant a turn.
static void wake_cpu(word cpu) {
    word old=__atomic_exchange_n(&notices.cpu[cpu].state,RESCAN,__ATOMIC_ACQ_REL);
    if (old!=IN_WAIT) return;
    // Aff1 selects the group. TargetList addresses only its 16 members.
    word dest=(WAKE_SGI<<24)|((cpu>>4)<<16)|(1UL<<(cpu&15));
    asm volatile("dsb ishst; msr icc_sgi1r_el1,%0; isb"::"r"(dest):"memory");
}

// Called under the EL0 queue lock after placement. A concurrent post
// either sees the route or wins the CAS race and is covered here.
static word route(word i,word cpu) {
    if (cpu>=notices.cpus) return 0;
    word token=read_word(&slots[i].ready);
    if (!token || claim(&notices.bell[i].pending,ASLEEP,ROUTED+cpu)) return 0;
    wake_cpu(cpu);
    return token;
}

static void ring(word target) {
    // Chain simultaneous producers so the receiver acquires every publication.
    word old=__atomic_exchange_n(&notices.bell[target-1].pending,POSTED_EVENT,__ATOMIC_ACQ_REL);
    if (old>=ROUTED) wake_cpu(old-ROUTED);
}
static int sleeping(word i) {
    return read_word(&notices.bell[i].pending)>=ASLEEP;
}
static int park(word i) {
    word *p=&notices.bell[i].pending;
    // If a post won the race, consume all earlier posts and return to
    // the caller to check its queues. A later post stays latched.
    if (claim(p,0,ASLEEP)) return 1;
    __atomic_exchange_n(p,0,__ATOMIC_ACQ_REL);
    return 0;
}

static void mask_line(word id,int enable) {
    volatile unsigned *reg=(volatile unsigned *)(notices.distributor+(enable ? 0x100 : 0x180));
    reg[id/32]=1u<<(id%32);
    asm volatile("dsb sy" ::: "memory");
}

static word counter(void) {
    word t;
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(t)::"memory");
    return t;
}

// Diagnostic only. Sample before leaving our own wait. A missing,
// timed or newer wait cannot be credited to the whole machine.
static word quiet_since(word now) {
    word last=0;
    for (word i=0;i<notices.cpus;i++) {
        word at=read_word(&notices.cpu[i].since);
        if (!at || at>now || read_word(&notices.cpu[i].state)!=IN_WAIT) return 0;
        if (at>last) last=at;
    }
    return now-last;
}

// The dispatcher enters with interrupts masked. Open the external
// priority band only here, outside every actor's measured interval.
__attribute__((section(".text.idle"),noinline))
static word idle(word cpu,word ticks) {
    word id;
    asm volatile("msr icc_pmr_el1,%0; isb"::"r"(255UL):"memory");
    if (ticks && claim(&notices.cpu[cpu].state,ACTIVE_CPU,IN_WAIT)) {
        if (ticks==K_INDEFINITE) {
            publish(&notices.cpu[cpu].since,counter());
            asm volatile("msr cntv_ctl_el0,xzr; dsb sy; isb; wfi" ::: "memory");
        } else {
            __atomic_add_fetch(&notices.timed,1,__ATOMIC_RELAXED);
            asm volatile("msr cntv_tval_el0,%0; msr cntv_ctl_el0,%1; isb; wfi"
                         ::"r"(ticks),"r"(1UL):"memory");
        }
    }
    asm volatile("mrs %0,icc_iar1_el1; msr cntv_ctl_el0,xzr; isb":"=r"(id)::"memory");
    Irq *source=0;
    for (word k=0;k<K_LINES;k++)
        if (id==notices.lines[k].id) source=&notices.lines[k];
    if (source) {
        mask_line(id,0);
        publish(&source->quiet,quiet_since(counter()));
    }
    if (id!=1023) {
        check(id==27 || source || id==WAKE_SGI);
        asm volatile("msr icc_eoir1_el1,%0; isb"::"r"(id):"memory");
    }
    asm volatile("msr icc_pmr_el1,%0; isb"::"r"(0xa0UL):"memory");
    // A scan always follows this call. Acquire even a racing post
    // whose interrupt has not yet reached the redistributor.
    publish(&notices.cpu[cpu].since,0);
    __atomic_exchange_n(&notices.cpu[cpu].state,ACTIVE_CPU,__ATOMIC_ACQ_REL);
    if (id==WAKE_SGI) __atomic_add_fetch(&notices.cpu[cpu].received,1,__ATOMIC_RELAXED);
    if (source) {
        __atomic_add_fetch(&source->count,1,__ATOMIC_RELEASE);
        if (source->owner) ring(source->owner);
    }
    return source && !source->owner;
}
