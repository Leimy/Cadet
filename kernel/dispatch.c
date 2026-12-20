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
    word reply[10];
} context;
enum { IDLE, POSTED, LOADING, PREPARED, ACTIVE, COMPLETE };
#define DATA __attribute__((section(".data.port"), aligned(16)))
word report[3] DATA;
static frame sched[CORES] DATA, endpoint DATA;
static context slots[CONTEXTS] __attribute__((section(".keel.contexts")));
static word busy DATA;
extern word tables[],vm_tables[];
extern char client_a_top[];
extern void scheduler(void),transport(void),load_actor(void);
extern word open_grant(word,word,word),close_grant(word,word),debit_slice(word,word);
extern _Noreturn void report_failure(word line);
#define check(p) do { if (!(p)) report_failure(__LINE__); } while (0)
_Static_assert(sizeof(frame)==272 && sizeof(context)%16==0,"aligned exception frames");
_Static_assert(CONTEXTS==19 && CORES==4,"update the boot mappings for this configuration");

static word read_word(word *p) { return __atomic_load_n(p,__ATOMIC_ACQUIRE); }
static void publish(word *p,word v) { __atomic_store_n(p,v,__ATOMIC_RELEASE); }
static int claim(word *p,word old,word next) {
    return __atomic_compare_exchange_n(p,&old,next,0,__ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE);
}
static resume enter(frame *f,word asid) {
    word base=asid>=7 ? EXTRA_ROOT(asid) : asid==6 ? (word)vm_tables : (word)(tables+(asid-1)*3*512);
    return (resume){f,base|(asid<<48)};
}
static void init(frame *f,word pc,word top,word arg) {
    f->pc=pc;
    f->sp=top;
    f->r[0]=arg;
    f->status=0x3c0; // trusted service, interrupts masked
}
void init_frames(void) {
    check(report[1]==1);
    init(&endpoint,(word)transport,(word)client_a_top,0);
    for (word i=0;i<CORES;i++)
        init(&sched[i],(word)scheduler,SCHED_STACKS+(i+1)*4096,i);
}
resume start_cpu(word cpu) { return enter(&sched[cpu],2); }

#include "launch.inc"
#include "delegation.inc"

// Every handoff gets a fresh identity, even when a slot is reused.
static void offer(context *s) {
    check(++s->version);
    publish(&s->phase,PREPARED);
    publish(&s->ready,s->version);
}

static resume dispatch(word cpu,frame *f) {
    word op=f->r[8],i=f->r[0],token=f->r[1];
    word quantum=op==K_CALL ? f->r[4] : f->r[2];
    f->r[0]=0;
    if (op==K_PUMP && claim(&busy,0,1)) return enter(&endpoint,1);
    if (i>=CONTEXTS) return start_cpu(cpu);
    context *s=&slots[i];
    if (op==K_PEEK) f->r[0]=read_word(&s->ready);
    if (op==K_LOAD && claim(&s->phase,POSTED,LOADING)) {
        init(&s->loader,(word)load_actor,LOADER_STACK+4096,s->size);
        return enter(&s->loader,ACTOR_ID(i)-1);
    }
    // A resumable endpoint receives two opaque words per call. Its grant
    // spans all replies. Only the issuer can retire an idle endpoint.
    if ((op!=K_RUN && op!=K_CALL) || !token || read_word(&s->ready)!=token ||
        !quantum || !claim(&s->ready,token,0)) return start_cpu(cpu);
    if ((op==K_CALL)!=s->service) {
        publish(&s->ready,token);
        return start_cpu(cpu);
    }
    check(claim(&s->phase,PREPARED,ACTIVE));
    if (s->service) {
        s->args[0]=f->r[2];
        s->args[1]=f->r[3];
    }
    if (!s->left) {
        s->left=open_grant(i,s->grant,++s->epoch);
        check(s->left==s->grant);
    }
    if (quantum>s->left) quantum=s->left;
    s->limit=quantum;
    s->reply[6]=cpu;
    s->reply[7]=ACTOR_ID(i);
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(s->start));
    asm volatile("msr cntv_cval_el0,%0; msr cntv_ctl_el0,%1; isb"
                 :: "r"(s->start+quantum),"r"(1UL):"memory");
    if (s->left==s->grant) s->reply[8]=s->start;
    return enter(&s->actor,s->reply[7]);
}

static resume loaded(word cpu,word i,word entry) {
    context *s=&slots[i];
    check(read_word(&s->phase)==LOADING);
    if (entry) {
        prepare(&s->actor,entry,s->ticket,s->grant);
        s->actor.status=0x340;
        word notify=s->conditional ? 0 : s->ticket;
        offer(s);
        // A load acknowledgement permits immediate use of the offered frame.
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

static resume actor_call(word cpu,word i,word now,word irq,word svc) {
    context *s=&slots[i];
    frame *f=&s->actor;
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
            return enter(f,s->reply[7]);
        }
        if (!s->conditional && f->r[8]==K_READ && (f->r[1]==1 || f->r[1]==2)) {
            word index=f->r[1]-1;
            s->reads|=1UL<<index;
            f->r[0]=s->args[index];
            return enter(f,s->reply[7]);
        }
    }
    word id=0;
    if (irq) asm volatile("mrs %0,icc_iar1_el1":"=r"(id));
    if (irq && id==1023) return enter(f,s->reply[7]);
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
    if ((yielded || (!s->service && irq)) && elapsed<s->left) {
        // The exception frame already contains the exact interrupted PC.
        // Debit this interval before allowing another CPU to claim it.
        word left=debit_slice(i,elapsed);
        check(left==s->left-elapsed);
        s->left=left;
        caller->r[0]=K_PAUSED;
        if (yielded) caller->r[1]=f->r[0];
        offer(s);
        return start_cpu(cpu);
    }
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
        publish(&busy,0); // no access to this saved frame after handing it off
        return start_cpu(cpu);
    }
    if (op==K_CLOCK) f->r[0]=report[0];
    if (op==K_STOP) {
        for (word k=0;k<CONTEXTS;k++) check(read_word(&slots[k].phase)==IDLE);
        register word off asm("x0")=0x84000008;
        asm volatile("hvc #0"::"r"(off):"memory");
    }
    if (i>=CONTEXTS) return enter(f,1);
    context *s=&slots[i];
    word phase=read_word(&s->phase);
    if (op==K_POST && phase==IDLE) {
        check(arg && arg!=~0UL && f->r[1] && f->r[1]<=0x7fffffff &&
              f->r[4] && f->r[4]<=FILE_LIMIT && f->r[5]<=K_SERVICE);
        s->ticket=arg;
        s->grant=f->r[1];
        s->args[0]=f->r[2];
        s->args[1]=f->r[3];
        s->size=f->r[4];
        s->conditional=f->r[5]==K_CONDITIONAL;
        s->service=f->r[5]==K_SERVICE;
        s->left=0;
        s->reads=s->begun=0;
        for (word k=0;k<10;k++) s->reply[k]=0;
        publish(&s->closed,0);
        publish(&s->phase,POSTED);
        f->r[0]=1;
    } else if (op==K_RETIRE && phase==PREPARED && s->service &&
               s->ticket==f->r[1] && claim(&s->ready,s->version,0)) {
        word left=s->left ? close_grant(i,0) : s->grant;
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
        if (f==&slots[i].actor) return actor_call(cpu,i,now,irq,svc);
    check(!irq && svc);
    if (f==&sched[cpu]) return dispatch(cpu,f);
    if (f==&endpoint) return message(cpu,f,now);
    for (word i=0;i<CONTEXTS;i++)
        if (f==&slots[i].loader && f->r[8]==K_READY) return loaded(cpu,i,f->r[0]);
    report_failure(__LINE__);
}
