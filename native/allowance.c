// Machine-owner policy. Only the trusted EL0 dispatchers and issuer have
// this mapping. Never hold the accounting lock over a yield, UART transfer,
// installed policy, actor turn or WFI.
#include "port.h"
#include "schedule.h"
extern void send_system_report(const SystemReport *r);

static word counter(void) {
    word t;
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(t)::"memory");
    return t;
}
static void lock(void) {
    while (__atomic_exchange_n(&state->budget.lock,1,__ATOMIC_ACQUIRE)) {}
}
static void release(void) {
    __atomic_store_n(&state->budget.lock,0,__ATOMIC_RELEASE);
}

void system_start(word hz) {
    SystemReport *b=&state->budget.current;
    b->epoch=1;
    b->period=hz;
    b->until=counter()+hz;
    b->left=b->service=hz/4;
    b->reserve_left=b->reserve=hz/100;
}

// Advance from the old boundary, not the observation. Missed periods
// never accumulate spendable credit or create a periodic interrupt.
static word refresh(SystemReport *b) {
    word at=counter();
    if (at>=b->until) {
        word periods=1+(at-b->until)/b->period;
        b->until+=periods*b->period;
        b->epoch+=periods;
        b->left=b->service;
        b->reserve_left=b->reserve;
    }
    return at;
}

// A bounded resident operation finishes at a safe point. The last
// operation can cross zero. Keep the excess visible outside the charge.
static void debit(word elapsed,word *left,word *spent,word *overrun) {
    word cost=elapsed<*left ? elapsed : *left;
    *left-=cost;
    *spent+=cost;
    *overrun+=elapsed-cost;
}

word dispatch_wait(word cpu,word scan) {
    SystemReport *b=&state->budget.current;
    word elapsed=counter()-scan;
    lock();
    word at=refresh(b),wait=0;
    if (b->left) {
        // Charge the ready-set scan and nonblocking interrupt check
        // for this dispatch opportunity, before any sponsored execution.
        debit(elapsed,&b->left,&b->spent,&b->overrun);
        b->turns++;
    } else {
        b->waiters|=1UL<<cpu;
        b->waits++;
        wait=b->until-at;
    }
    release();
    return wait;
}
void end_wait(word cpu) {
    lock();
    state->budget.current.waiters&=~(1UL<<cpu);
    release();
}
int system_empty(void) {
    lock();
    SystemReport *b=&state->budget.current;
    refresh(b);
    int empty=!b->left;
    release();
    return empty;
}

// Recovery is independent of ordinary dispatch. The counter samples cover
// validation, the balance transition, diagnostics and routing the wakeups.
// Framing and a minimal refusal remain possible with two empty accounts.
void system_request(const word *msg,word quiet) {
    SystemReport *b=&state->budget.current;
    SystemReport r;
    volatile word *out=(volatile word *)&r;
    word op=msg[1],wake=0;
    lock();
    word at=refresh(b);
    if (!b->reserve_left) {
        for (unsigned i=0;i<sizeof r/sizeof(word);i++) out[i]=0;
        r.status=SYS_EMPTY;
        r.at=at;
        r.until=b->until;
    } else {
        word status=SYS_OK;
        if (op==SYS_REFUEL) {
            if (msg[2]!=b->epoch) status=SYS_STALE;
            else if (state->budget.renewed==b->epoch) status=SYS_REPEAT;
            else if (b->left) status=SYS_ACTIVE;
            else {
                state->budget.renewed=b->epoch;
                b->left=b->service;
                b->renewals++;
                wake=b->waiters;
                status=SYS_RENEWED;
            }
        } else if (op!=SYS_READ) {
            if (state->budget.configured) status=SYS_CONFIGURED;
            else if (!b->left || b->waiters) status=SYS_ACTIVE;
            else {
                if (op>0x7fffffff || !msg[2] || !msg[3] || msg[2]>op ||
                    msg[3]>op-msg[2] || msg[4]>msg[2]) __builtin_trap();
                state->budget.configured=1;
                b->epoch++;
                b->period=op;
                b->until=at+op;
                b->service=msg[2];
                b->left=msg[4];
                b->reserve=b->reserve_left=msg[3];
                status=SYS_SET;
            }
        }
        b->status=status;
        b->at=at;
        b->quiet=quiet;
        b->timed=invoke(K_INTERRUPTS,K_TIMED_WAITS,0);
        for (unsigned i=0;i<sizeof r/sizeof(word);i++) out[i]=((const word *)b)[i];
        if (wake) {
            // The single issuer retains the serial visit across this
            // synchronous handoff. No other reserve user can enter. A peer
            // can meanwhile advance the period and spend its new service
            // credit, so bill this wake to the snapshot that authorized it.
            release();
            invoke(K_YIELD,SYSTEM_WAKE,0);
            lock();
        }
        debit(counter()-at,&r.reserve_left,&r.reserve_spent,&r.reserve_overrun);
        if (b->epoch==r.epoch) b->reserve_left=r.reserve_left;
        b->reserve_spent=r.reserve_spent;
        b->reserve_overrun=r.reserve_overrun;
    }
    release();
    send_system_report(&r);
}
