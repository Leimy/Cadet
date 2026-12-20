// Scheduling policy lives in EL0. A dispatcher on any CPU can try to
// enter an endpoint or consume a ready token. Keel makes each claim
// exclusive and returns control to the caller on yield or grant expiry.
#include "ipc.h"
#include "layout.h"
typedef unsigned long word;
typedef struct { word r[31],sp,pc,status; } frame;
typedef struct { frame *regs; word root; } resume;
typedef struct __attribute__((aligned(16))) {
    frame loader,actor;
    word phase,epoch,grant,start,ticket,size,args[2],reads;
    word conditional,closed,begun,event,token,ready;
    word reply[10];
} context;
enum { IDLE, POSTED, LOADING, PREPARED, ACTIVE, COMPLETE };
#define DATA __attribute__((section(".data.port"), aligned(16)))
word report[3] DATA;
static frame sched[CORES] DATA, endpoint DATA;
static context slots[CONTEXTS] DATA;
static word busy DATA;
extern word tables[],vm_tables[];
extern char client_a_top[],mux_top[],worker_b_top[];
extern void scheduler(void),transport(void),load_actor(void);
extern word open_grant(word,word,word),close_grant(word,word);
extern _Noreturn void report_failure(word line);
#define check(p) do { if (!(p)) report_failure(__LINE__); } while (0)
_Static_assert(sizeof(frame)==272 && sizeof(context)%16==0,"aligned exception frames");
_Static_assert(CONTEXTS==2 && CORES==4,"update the boot mappings for this configuration");

static word read_word(word *p) { return __atomic_load_n(p,__ATOMIC_ACQUIRE); }
static void publish(word *p,word v) { __atomic_store_n(p,v,__ATOMIC_RELEASE); }
static int claim(word *p,word old,word next) {
    return __atomic_compare_exchange_n(p,&old,next,0,__ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE);
}
static resume enter(frame *f,word asid) {
    word base=asid==6 ? (word)vm_tables : (word)(tables+(asid-1)*3*512);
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

static resume dispatch(word cpu,frame *f) {
    word op=f->r[8],i=f->r[0],token=f->r[1];
    f->r[0]=0;
    if (op==K_PUMP && claim(&busy,0,1)) return enter(&endpoint,1);
    if (i>=CONTEXTS) return start_cpu(cpu);
    context *s=&slots[i];
    if (op==K_PEEK) f->r[0]=read_word(&s->ready);
    if (op==K_LOAD && claim(&s->phase,POSTED,LOADING)) {
        init(&s->loader,(word)load_actor,(word)(i ? mux_top : worker_b_top),s->size);
        return enter(&s->loader,i ? 3 : 5);
    }
    if (op!=K_RUN || !token || !claim(&s->ready,token,0)) return start_cpu(cpu);

    check(claim(&s->phase,PREPARED,ACTIVE));
    check(open_grant(i,s->grant,++s->epoch)==s->grant);
    s->reply[6]=cpu;
    s->reply[7]=i ? 4 : 6;
    if (!s->conditional) publish(&s->event,s->ticket);
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(s->start));
    asm volatile("msr cntv_cval_el0,%0; msr cntv_ctl_el0,%1; isb"
                 :: "r"(s->start+s->grant),"r"(1UL):"memory");
    return enter(&s->actor,s->reply[7]);
}

static resume loaded(word cpu,word i,word entry) {
    context *s=&slots[i];
    check(read_word(&s->phase)==LOADING);
    if (entry) {
        prepare(&s->actor,entry,s->ticket,s->grant);
        s->actor.status=0x340;
        publish(&s->phase,PREPARED);
        publish(&s->ready,s->token);
    } else {
        s->reply[0]=s->ticket;
        s->reply[1]=K_REJECTED;
        s->reply[5]=s->grant;
        publish(&s->event,s->conditional ? ~0UL : s->ticket);
        publish(&s->phase,COMPLETE);
    }
    return start_cpu(cpu);
}

static resume actor_call(word cpu,word i,word now,word irq,word svc) {
    context *s=&slots[i];
    frame *f=&s->actor;
    check(read_word(&s->phase)==ACTIVE && cpu==s->reply[6]);
    if (!irq && !svc) f->r[8]=0;
    if (!irq && f->r[0]==s->ticket && now-s->start<s->grant) {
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
    asm volatile("msr cntv_ctl_el0,xzr; isb" ::: "memory");
    if (irq) {
        check(id==27);
        asm volatile("msr icc_eoir1_el1,%0; isb"::"r"(id));
    }
    word left=close_grant(i,now-s->start);
    check(left<=s->grant);
    s->reply[0]=s->ticket;
    if (s->conditional) {
        commit(s,f,irq || !left);
        if (!s->begun) publish(&s->event,~0UL);
    } else {
        s->reply[1]=irq || !left ? K_TIMEOUT : f->r[8]!=K_REPLY ? K_FAULT : K_OK;
        s->reply[2]=s->reply[1] ? 0 : f->r[0];
        s->reply[3]=s->reply[1] ? 0 : s->reads;
    }
    s->reply[4]=s->grant-left;
    s->reply[5]=left;
    s->reply[8]=s->start;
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
              f->r[4] && f->r[4]<=FILE_LIMIT && f->r[5]<=1 && f->r[7]);
        s->ticket=arg;
        s->grant=f->r[1];
        s->args[0]=f->r[2];
        s->args[1]=f->r[3];
        s->size=f->r[4];
        s->conditional=f->r[5];
        s->token=f->r[7];
        s->reads=s->begun=0;
        for (word k=0;k<10;k++) s->reply[k]=0;
        publish(&s->closed,0);
        publish(&s->phase,POSTED);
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
