// Trusted EL0 dispatch, validation and recovery. A separately loaded service
// can select the next eligible clerk, migration target and duration.
#include "port.h"
#include "schedule.h"

static word now(void) {
    word t;
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(t));
    return t;
}

#ifdef CLAIM_RACE
#include "race.h"
#endif

// Only protect short metadata updates. No policy or clerk runs under
// this lock. A reader pins the log against collection and slot reuse,
// but cannot prevent another CPU from taking the same offer.
static void lock_plan(Plan *p) {
    while (__atomic_exchange_n(&p->gate,1,__ATOMIC_ACQUIRE)) {}
}
static void unlock_plan(Plan *p) {
    __atomic_store_n(&p->gate,0,__ATOMIC_RELEASE);
}
static void drop(Plan *p,word cpu) {
    __atomic_fetch_and(&p->readers,~(1UL<<cpu),__ATOMIC_RELEASE);
}
static void assign(Plan *p,word cpu) {
    __atomic_store_n(&p->turn,cpu,__ATOMIC_RELEASE);
}

// Called by the serial service before posting the image. A group starts
// together, in rotating order. A conditional proposal gets one turn.
void place(word i,word cursor,word hz,word deferred,word conditional) {
    Plan *p=&plans[i];
    lock_plan(p);
    __atomic_store_n(&p->delay,0,__ATOMIC_RELAXED);
    __atomic_store_n(&p->grace,0,__ATOMIC_RELAXED);
    p->generation=p->log[0].miss_mask=p->loss.generation=0;
    p->queued_at=now();
#ifdef CLAIM_RACE
    barrier->arrived=barrier->at=0;
#endif
    p->count=0;
    p->conditional=conditional;
    p->first=cursor%CORES;
    p->fixed=!deferred;
#ifdef KEEL_NOTIFICATIONS
    // Keep returning to device dispatch while long clerks run.
    p->quantum=conditional ? ~0UL : hz/100;
#else
    p->quantum=deferred ? hz/100 : ~0UL;
#endif
    assign(p,deferred ? HELD_BACK : p->first);
    unlock_plan(p);
}
void release_group(word delay_ms,word grace_ms) {
    for (word i=0;i<RUN_SLOTS;i++) {
        Plan *p=&plans[i];
        if (__atomic_load_n(&p->turn,__ATOMIC_ACQUIRE)!=HELD_BACK) continue;
        lock_plan(p);
        __atomic_store_n(&p->grace,state->hz*grace_ms/1000,__ATOMIC_RELAXED);
        __atomic_store_n(&p->delay,state->hz*delay_ms/1000,__ATOMIC_RELAXED);
        p->queued_at=now();
        assign(p,p->first);
#ifdef KEEL_NOTIFICATIONS
        // Even a timer-control run starts with all peers asleep.
        invoke(K_ROUTE,i,p->first);
        if (delay_ms || grace_ms) invoke(K_ROUTE,i,(p->first+1)%CORES);
#endif
        unlock_plan(p);
    }
}

typedef struct { word generation,source,queued_at,seq,saved; } Offer;

// The EL0 watchdog chooses how late is too late. It can revoke only the
// generation it observed. A successful fence hands back the unchanged
// balance and a new offer, with the abandoned frame on a private bank.
static void watch(word i,word cpu) {
    Plan *p=&plans[i];
    if (!__atomic_load_n(&p->grace,__ATOMIC_RELAXED)) return;
    lock_plan(p);
    word at=now();
    if (p->turn<CORES && p->grace && !p->loss.generation &&
        p->generation && at-p->queued_at>=p->grace) {
        register word x0 asm("x0")=i,x1 asm("x1")=p->generation;
        register word x2 asm("x2")=at-p->grace,x8 asm("x8")=K_FENCE;
        asm volatile("svc #0" : "+r"(x0),"+r"(x1),"+r"(x2) : "r"(x8) : "memory");
        if (x0) {
            word old=x0-1,start=x1,left=x2;
            p->loss=(Loss){p->generation,old,start,now(),left,p->count,
                           p->log[p->count].miss_mask,0};
            __atomic_fetch_or(&state->offline,1UL<<old,__ATOMIC_RELEASE);
            drop(p,old);
            p->log[p->count].miss_mask=0;
            p->generation=invoke(K_PEEK,i,0);
            p->queued_at=now();
            assign(p,cpu);
        }
    }
    unlock_plan(p);
}

static int capture(word i,word cpu,int remote,Offer *o) {
    Plan *p=&plans[i];
    word src=__atomic_load_n(&p->turn,__ATOMIC_ACQUIRE);
    if (src>=CORES || (src!=cpu)!=remote) return 0;
    word offline=__atomic_load_n(&state->offline,__ATOMIC_ACQUIRE);
    int stranded=(offline>>src)&1;
    if (remote && !stranded && !__atomic_load_n(&p->delay,__ATOMIC_RELAXED)) return 0;
    lock_plan(p);
    int ok=0;
    if (src!=p->turn) goto done;
    // The original CPU may already have come back. The first replay
    // still goes to a different CPU.
    if (p->loss.generation && p->loss.seq==p->count && cpu==p->loss.cpu) goto done;
    if (remote && !stranded && (!p->delay || now()-p->queued_at<p->delay)) goto done;
#ifdef CLAIM_RACE
    // The test image admits just one thief for the second turn.
    if (remote && (p->count!=1 || cpu!=(src+1)%CORES)) goto done;
#endif
    word token=invoke(K_PEEK,i,0);
    // A timer can publish a new kernel token before the previous winner
    // has recorded the interval and selected the next queue.
    if (!token || (p->generation && token!=p->generation)) goto done;
    p->generation=token;
    *o=(Offer){token,src,p->queued_at,p->count,p->grace};
    __atomic_fetch_or(&p->readers,1UL<<cpu,__ATOMIC_RELAXED);
    ok=1;
done:
    unlock_plan(p);
    return ok;
}

static void discard(word mask,word cpu) {
    for (word i=0;i<RUN_SLOTS;i++)
        if (mask&(1UL<<i)) drop(&plans[i],cpu);
}

// Each endpoint has a private frame and credit book. Keel returns the
// actual call interval, even on failure, independently of the clerk turn.
static word choose(word service,word mask,word pos,word limit,Slice *trace) {
    word token=invoke(K_PEEK,service,0);
    register word x0 asm("x0")=service,x1 asm("x1")=token;
    register word x2 asm("x2")=mask,x3 asm("x3")=pos,x4 asm("x4")=limit,x8 asm("x8")=K_CALL;
    asm volatile("svc #0" : "+r"(x0),"+r"(x1),"+r"(x2),"+r"(x3) :
                 "r"(x4),"r"(x8) : "memory");
    trace->call_start=x3;
    trace->call_end=x2;
    return x0==K_PAUSED ? x1 : 0;
}

#ifdef KEEL_NOTIFICATIONS
// A pending steal or fence has a real deadline. Arm once for the
// earliest outstanding decision, never merely to check the serial port.
static word next_wait(word cpu) {
    word wait=__atomic_load_n(&state->idle_ticks,__ATOMIC_ACQUIRE);
    if (!wait) wait=K_INDEFINITE;
    for (word i=0;i<LIVE_SLOTS;i++) {
        Plan *p=&plans[i];
        if (!__atomic_load_n(&p->delay,__ATOMIC_RELAXED) &&
            !__atomic_load_n(&p->grace,__ATOMIC_RELAXED)) continue;
        lock_plan(p);
        if (p->turn<CORES && p->turn!=cpu) {
            word age=now()-p->queued_at;
            if (p->delay && invoke(K_PEEK,i,0)) {
                word left=p->delay>age ? p->delay-age : 0;
                if (left<wait) wait=left;
            }
            if (p->grace && !p->loss.generation) {
                // The fence is relative to the actual start and limit.
                // A late start can make our queue-based estimate early.
                word due=p->quantum+p->grace;
                word left=age<due ? due-age : p->grace;
                if (left<wait) wait=left;
            }
        }
        unlock_plan(p);
    }
    return wait;
}
#endif

static void run(word cpu,word *cursor) {
    Offer offers[RUN_SLOTS];
    word mask=0;
#ifdef KEEL_NOTIFICATIONS
    word scan=now();
#endif
    // Resident actors use the built-in policy. A clerk's installed
    // scheduler never sees their mask or pays for their decisions.
    for (word j=LIVE_SLOTS;j<RUN_SLOTS;j++)
        if (capture(j,cpu,0,&offers[j])) mask|=1UL<<j;
    if (!mask) for (word j=0;j<LIVE_SLOTS;j++)
        if (capture(j,cpu,0,&offers[j])) mask|=1UL<<j;
    // An idle dispatcher can offer one aged turn to its own policy.
    for (word j=0;!mask && j<LIVE_SLOTS;j++) {
        word k=(*cursor+j)%LIVE_SLOTS;
        if (capture(k,cpu,1,&offers[k])) mask=1UL<<k;
    }
    Pair *local=&state->pair[cpu+1],*pair=local;
#ifdef KEEL_NOTIFICATIONS
    if (invoke(K_IDLE,mask ? 0 : next_wait(cpu),0)) {
        // Visit the issuer before starting another full turn. In
        // particular a multi-byte command must not pay a turn per byte.
        discard(mask,cpu);
        return;
    }
    if (mask && state->continuous) {
        // This gate applies to regular work regardless of who paid for
        // the target actor. The serial recovery path stays outside it.
        word wait=dispatch_wait(cpu,scan);
        if (wait) {
            // No claim or log pin survives the wait. Always rescan, even
            // after an early wakeup, before asking for a fresh turn.
            discard(mask,cpu);
            invoke(K_IDLE,wait,0);
            end_wait(cpu);
            return;
        }
    }
#endif
    if (!mask) return;
    // The masks are disjoint. A program deciding a clerk placement
    // on another CPU cannot hold a network actor behind its pair lock.
    int clerks=mask<(1UL<<LIVE_SLOTS);
    if (clerks) {
        if (!acquire(local)) { discard(mask,cpu); return; }
        if (!local->enabled && __atomic_load_n(&state->pair[0].enabled,__ATOMIC_ACQUIRE)) {
            pair=&state->pair[0];
            if (!acquire(pair)) { unlock(local); discard(mask,cpu); return; }
        }
    }
    Slice trace={.cpu=cpu};

    // Rescue policy also covers the interval before first installation.
    word i=*cursor;
    while (!(mask&(1UL<<i))) i=(i+1)%RUN_SLOTS;
    word next=plans[i].fixed ? cpu : (cpu+1)%CORES,quantum=plans[i].quantum;
    // The failed call never reserved a turn. Offer the same mask and
    // cursor once to the standby, then use resident dispatch if needed.
    while (clerks && pair->current && !plans[i].conditional) {
        word service=pair->current;
        word n=service-RUN_SLOTS;
        // Preserve the original four-CPU position word for saved policies.
        word position=cpu|((*cursor%LIVE_SLOTS)<<8)|((CORES==4 ? 0 : CORES)<<16);
        word answer=choose(service,mask,position,state->service[n].limit,&trace);
        state->service[n].calls++;
        word slot=answer&255,target=(answer>>8)&255,ms=answer>>16;
        if (slot<LIVE_SLOTS && (mask&(1UL<<slot)) && target<CORES && ms>=10 && ms<=250) {
            i=slot;
            next=target;
            quantum=ms*state->hz/1000;
            trace.policy=state->service[n].id;
            break;
        }
        word at=now();
        state->service[n].last_start=trace.call_start;
        trace.call_start=trace.call_end=0;
        pair->current=pair->backup;
        pair->backup=0;
        state->service[n].successor=pair->current ? state->service[pair->current-RUN_SLOTS].id : 0;
        if (!pair->current && pair!=local) __atomic_store_n(&pair->enabled,0,__ATOMIC_RELEASE);
        // This publication hands the old service to the serial endpoint.
        // Do not touch it again. A local failure stays local even if a
        // shared installation exists.
        __atomic_store_n(&state->service[n].failed_at,at,__ATOMIC_RELEASE);
    }
    Plan *p=&plans[i];
    if (clerks) {
        if (pair!=local) unlock(pair);
        unlock(local);
    }
    discard(mask&~(1UL<<i),cpu);
    Offer o=offers[i];
    // Never refresh the token after a slow decision. Even a standby
    // answering a timed-out call is deciding about the original frame.
#ifdef CLAIM_RACE
    if (p->delay && o.seq==1) rendezvous(cpu,o.source);
#endif
    *cursor=(i+1)%RUN_SLOTS;
    register word x0 asm("x0")=i,x1 asm("x1")=o.generation,x2 asm("x2")=quantum;
    register word x8 asm("x8")=o.saved ? K_RUN_SAVED : K_RUN;
    asm volatile("svc #0" : "+r"(x0),"+r"(x1),"+r"(x2) : "r"(x8) : "memory");
    // Copy the SVC results out of caller-saved registers before locking.
    word outcome=x0;
    trace.start=x1;
    trace.end=x2;
    lock_plan(p);
    if (outcome==K_FENCED) {
        // The watchdog already dropped our pin. This slot may even have
        // been reused. Only this CPU's availability can change.
        __atomic_fetch_and(&state->offline,~(1UL<<cpu),__ATOMIC_RELEASE);
        unlock_plan(p);
        return;
    }
    Slice *entry=&p->log[o.seq];
    if (outcome==K_MISSED) {
        // Another CPU may already be several turns ahead. Only append
        // evidence to this generation, never touch its successor.
        if (o.generation==p->loss.generation) p->loss.miss_mask|=1UL<<cpu;
        else entry->miss_mask|=1UL<<cpu;
    } else {
        if (o.seq!=p->count || o.seq>=MAX_SLICES) __builtin_trap();
        trace.source=o.source;
        trace.generation=o.generation;
        trace.queued_at=o.queued_at;
        trace.miss_mask=entry->miss_mask;
        *entry=trace;
        p->count++;
        if (outcome==K_PAUSED) {
#ifdef KEEL_NOTIFICATIONS
            // The interactive session collects only final grant receipts
            // for resident actors. Their private trace may wrap.
            if (i>=LIVE_SLOTS && state->continuous && p->count==MAX_SLICES) p->count=0;
#endif
            if (p->count>=MAX_SLICES) __builtin_trap();
            p->log[p->count].miss_mask=0;
            p->queued_at=now();
            assign(p,next);
#ifdef KEEL_NOTIFICATIONS
            // Still holding the plan lock. Route a parked turn to its
            // new queue, or notify that queue immediately if ready.
            p->generation=state->ipi ? invoke(K_ROUTE,i,next) : invoke(K_PEEK,i,0);
#else
            p->generation=invoke(K_PEEK,i,0);
#endif
        } else assign(p,LOG_READY);
    }
    drop(p,cpu);
    unlock_plan(p);
}

#ifdef KEEL_NOTIFICATIONS
// An interrupt or actor completion can race the issuer's last check
// before yield. Coalesce visits here, outside Keel. No CPU waits for
// the owner. Either its final CAS fails or a new caller takes over.
enum { VACANT, VISITING, RECHECK };
static void pump(void) {
    word *gate=&state->visits;
    if (__atomic_exchange_n(gate,RECHECK,__ATOMIC_ACQ_REL)!=VACANT) return;
    for (;;) {
        __atomic_exchange_n(gate,VISITING,__ATOMIC_ACQ_REL);
        word request=invoke(K_PUMP,0,0);
        // Bootstrap replies request a synchronous handoff. Only this
        // dispatcher invokes the loader and publishes initial routes.
        if (request==RELEASE_TICKET) release_group(state->delay_ms,state->grace_ms);
        else if (request==SYSTEM_WAKE) {
            // K_ROUTE sets RESCAN before raising an IPI, also covering
            // a waiter between publishing its intent and entering WFI.
            for (word i=0;i<RUN_SLOTS;i++) {
                Plan *p=&plans[i];
                lock_plan(p);
                if (p->turn<CORES && invoke(K_PEEK,i,0)) invoke(K_ROUTE,i,p->turn);
                unlock_plan(p);
            }
        }
        else if (request) {
            word i=request-1;
            // A conditional actor publishes its start while still running.
            // Arrange an independent dispatcher to deliver that notice.
            invoke(K_LOAD,i,i<LIVE_SLOTS && plans[i].conditional ? 1 : 0);
            if (i<RUN_SLOTS) {
                Plan *p=&plans[i];
                lock_plan(p);
                // A renewed continuation still belongs to its last queue.
                if (p->turn<CORES && (i>=LIVE_SLOTS || !p->count)) invoke(K_ROUTE,i,p->turn);
                unlock_plan(p);
            }
        }
        else {
            word expected=VISITING;
            if (__atomic_compare_exchange_n(gate,&expected,VACANT,0,
                                            __ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE)) return;
        }
    }
}
#endif

__attribute__((section(".text.scheduler"))) void scheduler(word cpu) {
    word cursor=0;
#ifdef KEEL_NOTIFICATIONS
    if (!cpu) pump(); // start the issuer before the first wait
    while (!__atomic_load_n(&state->cpus,__ATOMIC_ACQUIRE)) {}
#endif
    for (;;) {
        for (word i=0;i<LIVE_SLOTS;i++) watch(i,cpu);
        run(cpu,&cursor);
#ifdef KEEL_NOTIFICATIONS
        pump();
#else
        for (word i=0;i<CONTEXTS;i++) invoke(K_LOAD,i,0);
        invoke(K_PUMP,0,0);
#endif
    }
}
