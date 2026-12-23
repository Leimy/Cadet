// Scheduling policy lives in EL0. A dispatcher on any CPU can try to
// enter an endpoint or consume a ready token. Keel makes each claim
// exclusive and returns control to the caller on yield, preemption or grant expiry.
#include "ipc.h"
#include "layout.h"
typedef unsigned long word;
typedef struct { word r[31],sp,pc,status; } frame;
typedef struct { frame *regs; word root; } resume;
typedef struct __attribute__((aligned(16))) {
    frame loader,actor;
    word phase,epoch,grant,limit,start,ticket,size,args[2],reads;
    word service,conditional,closed,begun,event,version,ready,left;
    word banked,alternate,lease,pinned,saved_reads,renewable;
    word reply[10];
} context;
enum { IDLE, POSTED, LOADING, PREPARED, ACTIVE, COMPLETE, DRAINED };
#define DATA __attribute__((section(".data.port"), aligned(16)))
word report[3] DATA;
static frame endpoint DATA;
#ifdef KEEL_NOTIFICATIONS
#include "notify.h"
static frame sched[CPU_SLOTS] __attribute__((section(".keel.smp"),aligned(16)));
#else
static frame sched[CPU_SLOTS] DATA;
#endif
static context slots[CONTEXTS] __attribute__((section(".keel.contexts")));
static word busy DATA;
extern word tables[],vm_tables[];
extern char client_a_top[];
extern void scheduler(void),transport(void),load_actor(void),save_bank(void);
extern word open_grant(word,word,word),close_grant(word,word),debit_slice(word,word);
extern _Noreturn void report_failure(word line);
#define check(p) do { if (!(p)) report_failure(__LINE__); } while (0)
_Static_assert(sizeof(frame)==272 && sizeof(context)%16==0,"aligned exception frames");
_Static_assert(CONTEXTS==23 && CPU_SLOTS<64,"update the boot mappings for this configuration");

static word read_word(word *p) { return __atomic_load_n(p,__ATOMIC_ACQUIRE); }
static void publish(word *p,word v) { __atomic_store_n(p,v,__ATOMIC_RELEASE); }
static int claim(word *p,word old,word next) {
    return __atomic_compare_exchange_n(p,&old,next,0,__ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE);
}
static resume enter(frame *f,word asid) {
    word base=asid>=BANK_ASID(0) ? BANK_ROOT(asid-BANK_ASID(0)) :
              asid>=7 ? EXTRA_ROOT(asid) : asid==6 ? (word)vm_tables : (word)(tables+(asid-1)*3*512);
    return (resume){f,base|(asid<<48)};
}
static void init(frame *f,word pc,word top,word arg) {
    f->pc=pc;
    f->sp=top;
    f->r[0]=arg;
    f->status=0x3c0; // trusted service, interrupts masked
}
static void setup_frames(word count) {
    check(report[1]==1);
    init(&endpoint,(word)transport,(word)client_a_top,count);
    for (word i=0;i<count;i++)
        init(&sched[i],(word)scheduler,SCHED_STACKS+(i+1)*4096,i);
}
resume start_cpu(word cpu) { return enter(&sched[cpu],2); }

#ifdef KEEL_NOTIFICATIONS
// CPU 0 publishes the actual count only after all redistributors are up.
// No boot polling remains once the dispatchers enter EL0.
__attribute__((section(".text.idle"),noinline))
resume boot_cpu(word cpu,word count) {
    static word online DATA;
    __atomic_fetch_or(&online,1UL<<cpu,__ATOMIC_ACQ_REL);
    if (cpu) {
        while (!read_word(&notices.cpus)) {}
    } else {
        check(count>=MIN_CPUS && count<=CPU_SLOTS);
        while (read_word(&online)!=(1UL<<count)-1) {}
        setup_frames(count);
        publish(&notices.cpus,count);
    }
    return start_cpu(cpu);
}
#else
void init_frames(void) { setup_frames(CPU_SLOTS); }
#endif

#include "launch.inc"
#include "delegation.inc"
#ifdef KEEL_NOTIFICATIONS
#include "notify.inc"
#else
static int sleeping(word i) { (void)i; return 0; }
#endif

// Every handoff gets a fresh identity, even when a slot is reused.
static void offer(context *s) {
    check(++s->version);
    publish(&s->phase,PREPARED);
    publish(&s->ready,s->version);
}

static resume launch(context *s) {
    word at;
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(at));
    publish(&s->start,at);
    if (s->left==s->grant) s->reply[8]=at;
    // Resolve every reference before making the run revocable.
    resume result=enter(s->alternate ? &s->loader : &s->actor,s->reply[7]);
    asm volatile("msr cntv_cval_el0,%0; msr cntv_ctl_el0,%1; isb"
                 :: "r"(at+s->limit),"r"(1UL):"memory");
    if (s->banked && !s->alternate) {
        publish(&s->pinned,1);
        publish(&s->lease,s->version);
    }
    return result;
}

static resume dispatch(word cpu,frame *f) {
    word op=f->r[8],i=f->r[0],token=f->r[1];
    word quantum=op==K_CALL ? f->r[4] : f->r[2];
    f->r[0]=0;
#ifdef KEEL_NOTIFICATIONS
    if (op==K_IDLE) {
        f->r[0]=idle(cpu,i);
        return start_cpu(cpu);
    }
#endif
    if (op==K_PUMP && claim(&busy,0,1)) return enter(&endpoint,1);
    if (i>=CONTEXTS) return start_cpu(cpu);
    context *s=&slots[i];
    // The caller chooses the cutoff. A trap and revocation compete
    // for the very same running generation. Neither waits for the other.
    if (op==K_FENCE && token && read_word(&s->lease)==token &&
        read_word(&s->start)+read_word(&s->limit)<=quantum && claim(&s->lease,token,0)) {
        f->r[0]=s->reply[6]+1;
        f->r[1]=s->start;
        f->r[2]=s->left;
        s->alternate=1;
        s->reads=s->saved_reads;
        offer(s);
        return start_cpu(cpu);
    }
#ifdef KEEL_NOTIFICATIONS
    if (op==K_ROUTE) f->r[0]=route(i,token);
#endif
    if (op==K_PEEK) {
        f->r[0]=read_word(&s->ready);
        if (sleeping(i)) f->r[0]=0;
    }
    if (op==K_LOAD && claim(&s->phase,POSTED,LOADING)) {
#ifdef KEEL_NOTIFICATIONS
        // Optional one-based CPU to notify on an in-flight event.
        notices.bell[i].listener=token<=notices.cpus ? token : 0;
#endif
        init(&s->loader,(word)load_actor,LOADER_STACK+4096,s->size);
        return enter(&s->loader,ACTOR_ID(i)-1);
    }
    // A resumable endpoint receives two opaque words per call. Its grant
    // spans all replies. Only the issuer can retire an idle endpoint.
    if ((op!=K_RUN && op!=K_RUN_SAVED && op!=K_CALL) || !token || read_word(&s->ready)!=token ||
        !quantum || !claim(&s->ready,token,0)) return start_cpu(cpu);
    if ((op==K_CALL)!=s->service || sleeping(i)) {
        publish(&s->ready,token);
        return start_cpu(cpu);
    }
    check(claim(&s->phase,PREPARED,ACTIVE));
    if (s->service) {
        s->args[0]=f->r[2];
        s->args[1]=f->r[3];
    }
    if (!s->left) {
        s->banked=op==K_RUN_SAVED && !s->conditional && i<BANKS;
        s->left=open_grant(i,s->grant,++s->epoch);
        check(s->left==s->grant);
    }
    if (quantum>s->left) quantum=s->left;
    publish(&s->limit,quantum);
    s->reply[6]=cpu;
    s->reply[7]=s->alternate ? BANK_ASID(i) : ACTOR_ID(i);
    if (s->banked && !s->alternate) {
        // This loader alone has both writable banks. No other CPU can
        // run the endpoint until the loader returns to this dispatcher.
        init(&s->loader,(word)save_bank,LOADER_STACK+4096,0);
        return enter(&s->loader,ACTOR_ID(i)-1);
    }
    return launch(s);
}

static resume loaded(word cpu,word i,word entry) {
    context *s=&slots[i];
    if (read_word(&s->phase)==ACTIVE) {
        check(s->banked && !s->alternate && s->reply[6]==cpu);
        // The loader frame becomes the saved continuation in the other root.
        for (word k=0;k<31;k++) s->loader.r[k]=s->actor.r[k];
        s->loader.sp=s->actor.sp;
        s->loader.pc=s->actor.pc;
        s->loader.status=s->actor.status;
        s->saved_reads=s->reads;
        return launch(s);
    }
    check(read_word(&s->phase)==LOADING);
    if (entry) {
        prepare(&s->actor,entry,s->ticket,s->grant);
        s->actor.status=0x340;
        word notify=s->conditional ? 0 : s->ticket;
        if (s->renewable) publish(&s->phase,DRAINED);
        else offer(s);
        // A renewable frame still needs its first grant after this ack.
        if (notify) publish(&s->event,notify);
    } else {
        s->reply[0]=s->ticket;
        s->reply[1]=K_REJECTED;
        s->reply[5]=s->grant;
        publish(&s->phase,COMPLETE);
        publish(&s->event,s->conditional ? ~0UL : s->ticket);
    }
    return start_cpu(cpu);
}

static resume resume_actor(context *s,frame *f) {
    resume result=enter(f,s->reply[7]);
    if (s->banked && !s->alternate) publish(&s->lease,s->version);
    return result;
}

static resume actor_call(word cpu,word i,frame *f,word now,word irq,word svc) {
    context *s=&slots[i];
    // x1 in the suspended dispatcher is the original K_RUN token.
    // A revoked CPU can only finish its own timer and unpin the old bank.
    if (f==&s->actor && s->banked && !claim(&s->lease,sched[cpu].r[1],0)) {
        asm volatile("msr cntv_ctl_el0,xzr; isb" ::: "memory");
        if (irq) {
            word id;
            asm volatile("mrs %0,icc_iar1_el1":"=r"(id));
            if (id==27) asm volatile("msr icc_eoir1_el1,%0; isb"::"r"(id));
        }
        sched[cpu].r[0]=K_FENCED;
        publish(&s->pinned,0);
        return start_cpu(cpu);
    }
    check(read_word(&s->phase)==ACTIVE && cpu==s->reply[6]);
    if (!irq && !svc) f->r[8]=0;
    word elapsed=now-s->start;
    // A late syscall cannot beat a pending timer interrupt. Bound the
    // whole service invocation, including all its reads, on every exit.
    int expired=s->service && elapsed>=s->limit;
    if (!irq && !expired && f->r[0]==s->ticket && elapsed<s->left) {
        if (s->conditional && f->r[8]==K_BEGIN && !s->begun) {
            s->begun=1;
            publish(&s->event,s->ticket);
#ifdef KEEL_NOTIFICATIONS
            word listener=notices.bell[i].listener;
            if (listener) wake_cpu(listener-1);
#endif
            return resume_actor(s,f);
        }
        if (!s->conditional && f->r[8]==K_READ && (f->r[1]==1 || f->r[1]==2)) {
            word index=f->r[1]-1;
            s->reads|=1UL<<index;
            f->r[0]=s->args[index];
            return resume_actor(s,f);
        }
    }
    int waiting=0;
#ifdef KEEL_NOTIFICATIONS
    if (!irq && svc && !s->service && !s->banked && !s->conditional && elapsed<s->left) {
        word sel=f->r[0];
        if (f->r[8]==K_SIGNAL && sel<2 && notices.bell[i].peer[sel]) {
            ring(notices.bell[i].peer[sel]);
            return resume_actor(s,f);
        }
        if (f->r[8]==K_REARM && notices.lines[K_ACTOR_LINE].owner==i+1) {
            mask_line(notices.lines[K_ACTOR_LINE].id,1);
            return resume_actor(s,f);
        }
        if (f->r[8]==K_WAIT && (notices.bell[i].peer[0] || notices.bell[i].peer[1])) {
            if (!park(i)) return resume_actor(s,f);
            waiting=1;
        }
    }
#endif
    word id=0;
    if (irq) asm volatile("mrs %0,icc_iar1_el1":"=r"(id));
    if (irq && id==1023) return resume_actor(s,f);
    asm volatile("msr cntv_ctl_el0,xzr; isb" ::: "memory");
    if (irq) {
        check(id==27);
        asm volatile("msr icc_eoir1_el1,%0; isb"::"r"(id));
    }
    if (s->service) s->reply[3]=elapsed;
    if (expired) elapsed=s->limit; // timer delivery lag is outside the call grant
    frame *caller=&sched[cpu];
    caller->r[1]=s->start;
    caller->r[2]=now;
    // Yield returns its value in x1, so expose the dispatch sample in x3.
    if (s->service) caller->r[3]=s->start;
    int yielded=s->service && !expired && !irq && svc && f->r[8]==K_YIELD;
    if ((yielded || waiting || (!s->service && irq)) && elapsed<s->left) {
        // The exception frame already contains the exact interrupted PC.
        // Debit this interval before allowing another CPU to claim it.
        word left=debit_slice(i,elapsed);
        check(left==s->left-elapsed);
        publish(&s->left,left);
        caller->r[0]=K_PAUSED;
        if (yielded) caller->r[1]=f->r[0];
        offer(s);
        return start_cpu(cpu);
    }
#ifdef KEEL_NOTIFICATIONS
    // No operation above took effect at or past expiry. Retry a trapped
    // SVC at its own PC. An IRQ already saved the next instruction.
    if (s->renewable && elapsed>=s->left && (irq || svc)) {
        if (!irq) f->pc-=4;
        check(!close_grant(i,elapsed));
        s->left=0; // retain grant size for retirement before any renewal
        caller->r[0]=K_PAUSED;
        publish(&s->phase,DRAINED);
        return start_cpu(cpu);
    }
#endif
    caller->r[0]=K_FINISHED;
    word left=close_grant(i,elapsed);
    check(left==(elapsed<s->left ? s->left-elapsed : 0));
    s->reply[0]=s->ticket;
    if (s->conditional) {
        commit(s,f,irq || !left);
        if (!s->begun) publish(&s->event,~0UL);
    } else if (s->service) {
        s->reply[1]=!left ? K_TIMEOUT : expired ? K_DEADLINE : K_FAULT;
    } else {
        s->reply[1]=irq || !left ? K_TIMEOUT : f->r[8]!=K_REPLY ? K_FAULT : K_OK;
        s->reply[2]=s->reply[1] ? 0 : f->r[0];
        s->reply[3]=s->reply[1] ? 0 : s->reads;
    }
    s->reply[4]=s->grant-left;
    s->reply[5]=left;
    s->reply[9]=now;
    publish(&s->phase,COMPLETE);
    return start_cpu(cpu);
}

static resume message(word cpu,frame *f,word now) {
    word op=f->r[8],arg=f->r[0],i=op==K_POST ? f->r[6] : arg;
    f->r[0]=0;
    if (op==K_YIELD) {
        sched[cpu].r[0]=arg; // one opaque reply to K_PUMP
        publish(&busy,0); // no access to this saved frame after handing it off
        return start_cpu(cpu);
    }
    if (op==K_CLOCK) f->r[0]=report[0];
#ifdef KEEL_NOTIFICATIONS
    if (op==K_INTERRUPTS) {
        word n=f->r[1];
        if (arg==K_IPIS && n<notices.cpus) f->r[0]=read_word(&notices.cpu[n].received);
        if (arg==K_TIMED_WAITS) f->r[0]=read_word(&notices.timed);
        if (arg==K_IRQS && n<K_LINES) f->r[0]=read_word(&notices.lines[n].count);
        if (arg==K_QUIET && n<K_LINES) f->r[0]=read_word(&notices.lines[n].quiet);
    }
    if (op==K_REARM) mask_line(notices.lines[K_ISSUER_LINE].id,1);
    if (op==K_SIGNAL) ring(notices.lines[K_ACTOR_LINE].owner);
#endif
    if (op==K_STOP) {
        for (word k=0;k<CONTEXTS;k++) check(read_word(&slots[k].phase)==IDLE ||
            (read_word(&slots[k].phase)==COMPLETE && slots[k].alternate));
        register word off asm("x0")=0x84000008;
        asm volatile("hvc #0"::"r"(off):"memory");
    }
    if (i>=CONTEXTS) return enter(f,1);
    context *s=&slots[i];
    word phase=read_word(&s->phase);
#ifdef KEEL_NOTIFICATIONS
    // Only the issuer can fund an empty continuation. No ready token
    // exists here. A successful renewal publishes one fresh generation.
    if (phase==DRAINED) {
        if (op==K_BALANCE) f->r[0]=K_EMPTY;
        if (op==K_RENEW && f->r[1] && f->r[1]<=0x7fffffff) {
            s->grant=f->r[1];
            offer(s);
            f->r[0]=1;
        }
    }
    // The issuer samples a parked grant. A running actor has no such receipt.
    if (op==K_BALANCE && phase==PREPARED) {
        word token=read_word(&s->ready);
        if (token && sleeping(i)) {
            word left=read_word(&s->left);
            // Reject a sample that crossed a concurrent claim and re-park.
            if (read_word(&s->ready)==token) f->r[0]=left;
        }
    }
#endif
    if (op==K_POST && phase==IDLE) {
#ifdef KEEL_NOTIFICATIONS
        s->renewable=f->r[5]==K_RENEWABLE;
#endif
        check(arg && arg!=~0UL && (s->renewable ? !f->r[1] : f->r[1]>0) && f->r[1]<=0x7fffffff &&
              f->r[4] && f->r[4]<=FILE_LIMIT && (s->renewable || f->r[5]<=K_SERVICE));
        s->ticket=arg;
        s->grant=f->r[1];
        s->args[0]=f->r[2];
        s->args[1]=f->r[3];
        s->size=f->r[4];
        s->conditional=f->r[5]==K_CONDITIONAL;
        s->service=f->r[5]==K_SERVICE;
        s->banked=0;
        s->alternate=0;
        s->left=0;
        s->reads=s->begun=0;
        for (word k=0;k<10;k++) s->reply[k]=0;
        publish(&s->closed,0);
        publish(&s->phase,POSTED);
        f->r[0]=1;
    } else if (op==K_RETIRE && (s->service || s->renewable) && s->ticket==f->r[1]) {
        word token=read_word(&s->ready);
        if (phase!=DRAINED && (phase!=PREPARED || !token || !claim(&s->ready,token,0)))
            return enter(f,1);
        word left=phase==DRAINED ? 0 : s->left ? close_grant(i,0) : s->grant;
        check(left<=s->grant);
        s->reply[0]=s->ticket;
        s->reply[4]=s->grant-left;
        s->reply[5]=left;
        publish(&s->phase,COMPLETE);
        f->r[0]=1;
    } else if (op==K_WITHDRAW && phase==ACTIVE) withdraw(s,f->r[1],now);
    else if (op==K_EVENT) f->r[0]=read_word(&s->event);
    else if (phase==COMPLETE && op==K_FETCH && f->r[1]<10)
        f->r[0]=s->reply[f->r[1]];
    else if (phase==COMPLETE && op==K_RELEASE) {
        if (s->alternate && read_word(&s->pinned)) return enter(f,1);
        f->r[0]=1;
        publish(&s->event,0);
        publish(&s->phase,IDLE);
    }
    return enter(f,1);
}

// The trap stack selects the caller. No user-supplied CPU or role.
resume handle(word cpu,frame *f,word now,word irq) {
    word esr;
    asm volatile("mrs %0,esr_el1":"=r"(esr));
    word svc=esr==0x56000000;
    for (word i=0;i<CONTEXTS;i++)
        if (f==&slots[i].actor || (f==&slots[i].loader && slots[i].alternate))
            return actor_call(cpu,i,f,now,irq,svc);
    check(!irq && svc);
    if (f==&sched[cpu]) return dispatch(cpu,f);
    if (f==&endpoint) return message(cpu,f,now);
    for (word i=0;i<CONTEXTS;i++)
        if (f==&slots[i].loader && f->r[8]==K_READY) return loaded(cpu,i,f->r[0]);
    report_failure(__LINE__);
}
