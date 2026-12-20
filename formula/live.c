// A persistent, single-flight guest. Each phase has one owning CPU.
// The release/acquire handoff also protects the request and reply buffers.
#include "live.h"
#ifdef NATIVE
#include "layout.h"
#include "actor.h"
#ifndef STORAGE
#define LIVE_ROUTER
#include "route.h"
#endif
#endif
typedef struct { word r[31],sp,pc,status; } frame;
extern frame vm_frame;
extern char vm_top[], worker[], vm_tables[];
extern word deposit(word,word), debit(word), finish_grant(void), report[];
extern _Noreturn void report_failure(word line);
#define check(p) do { if (!(p)) report_failure(__LINE__); } while (0)
enum { START, RECEIVE, SPONSOR, RUN, SEND };
static struct {
    LiveRequest job;
    word phase,epoch,grant,start;
    frame *scheduler;
    word reply[6];
#ifdef NATIVE
    word reads,router;
#endif
} s __attribute__((section(".data.port")));
static void advance(word phase) {
    __atomic_store_n(&s.phase,phase,__ATOMIC_RELEASE);
}

static volatile unsigned *const uart=(volatile unsigned *)0x09000000;
static void send_words(const word *data,word count) {
    const unsigned char *p=(const unsigned char *)data;
    for (word i=0;i<count*8;i++) {
        while (uart[6] & 32) {}
        uart[0]=p[i];
    }
}
static void receive(void *data,word count) {
    unsigned char *p=data;
    for (word i=0;i<count;i++) {
        while (uart[6] & 16) {}
        p[i]=uart[0];
    }
}
#ifdef NATIVE
#include "../native/launch.inc"
#endif
#ifdef LIVE_ROUTER
#include "../native/route.inc"
#endif
static frame *launch(frame *scheduler) {
    s.scheduler=scheduler;
    check(deposit(s.grant,++s.epoch)==s.grant);
#ifdef NATIVE
    prepare(scheduler->r[0],s.router);
#else
    // The VM's private data becomes accessible only under its own root.
    word table=(word)vm_tables|(6UL<<48);
    asm volatile("msr ttbr0_el1,%0; isb"::"r"(table):"memory");
    for (word i=0;i<sizeof(LiveRequest);i++)
        ((volatile char *)&inbox)[i]=((char *)&s.job)[i];
    vm_frame.sp=(word)vm_top;
    vm_frame.pc=(word)worker;
#endif
    vm_frame.status=0x340;
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(s.start));
    asm volatile("msr cntv_cval_el0,%0; msr cntv_ctl_el0,%1; isb"
                 :: "r"(s.start+s.grant),"r"(1UL):"memory");
    return &vm_frame;
}
static frame *complete(frame *f,word now,word irq) {
    word id=0;
    if (irq) asm volatile("mrs %0,icc_iar1_el1":"=r"(id));
    asm volatile("msr cntv_ctl_el0,xzr; isb; msr cpacr_el1,xzr; isb" ::: "memory");
    if (irq) {
        check(id==27);
        asm volatile("msr icc_eoir1_el1,%0; isb"::"r"(id));
    }
    word left=debit(now-s.start);
    check(finish_grant()==left);
    s.reply[0]=s.job.ticket;
    s.reply[1]=irq || !left ? 1 : f->r[8]!=RESULT || f->r[1]>3 ? 2 : 0;
    s.reply[2]=s.reply[1] ? 0 : f->r[0];
    s.reply[3]=s.reply[1] ? 0 : f->r[1];
#ifdef LIVE_ROUTER
    if (s.router) decide(f,left,irq);
#endif
    s.reply[4]=s.grant-left;
    s.reply[5]=left;
    advance(SEND);
    return s.scheduler;
}
#ifdef STORAGE
#include "../storage/guest.inc"
#endif
frame *handle(word cpu,frame *f,word now,word irq) {
    if (f==&vm_frame) {
#ifdef LIVE_ROUTER
        word root;
        asm volatile("mrs %0,ttbr0_el1":"=r"(root));
        check(cpu==0 && root==native_root && (root>>48)==(s.router ? 4 : 6));
#endif
        word esr;
        asm volatile("mrs %0,esr_el1":"=r"(esr));
        if (!irq && esr!=0x56000000) f->r[8]=0;
#ifdef NATIVE
#ifdef LIVE_ROUTER
        if (s.router) {
            if (!irq && propose(f)) return f;
            return complete(f,now,irq);
        }
#endif
        if (!irq && f->r[8]==READ_WORK && f->r[0]==s.job.ticket &&
            (f->r[1]==UNITS || f->r[1]==RATE)) {
            s.reads|=f->r[1];
            f->r[0]=f->r[1]==UNITS ? s.job.units : s.job.rate;
            return f; // The same deadline continues across reads.
        }
        f->r[1]=s.reads;
#endif
        return complete(f,now,irq);
    }
    check(!irq);
    word phase=__atomic_load_n(&s.phase,__ATOMIC_ACQUIRE);
    if (cpu==1 && phase==START) {
#ifdef STORAGE
        storage_read();
#else
#ifdef NATIVE
        check(report[1]==1);
        word hello[]={NATIVE_HELLO,report[0],183}; // EM_AARCH64
#else
        word hello[]={0x434144455401,report[0]};
#endif
        send_words(hello,sizeof hello/sizeof *hello);
        advance(RECEIVE);
    } else if (cpu==1 && phase==RECEIVE) {
        receive(&s.job,5*8);
        if (!s.job.ticket) {
            register word poweroff asm("x0")=0x84000008;
            asm volatile("hvc #0"::"r"(poweroff):"memory");
        }
#ifdef NATIVE
        s.router=s.job.ticket==ROUTE_TICKET;
        if (s.router) {
            s.job.ticket=s.job.units;
            check(s.job.ticket);
            receive(s.job.chunk,sizeof(RouteNames));
            route.proposed=0;
            __atomic_store_n(&route.closed,0,__ATOMIC_RELEASE);
        }
        check(s.job.size && s.job.size<=FILE_LIMIT);
        receive((void *)FILE_BASE,s.job.size);
#else
        check(s.job.size && s.job.size<=sizeof s.job.chunk);
        receive(s.job.chunk,s.job.size);
#endif
#ifdef LIVE_ROUTER
        word supervisor=s.router;
#endif
        advance(SPONSOR);
#ifdef LIVE_ROUTER
        if (supervisor) route_control();
#endif
#endif
    } else if (cpu==2 && phase==SPONSOR) {
#ifdef STORAGE
        check(f->r[8]==OFFER && s.job.milliseconds<=f->r[0]);
#endif
        check(s.job.milliseconds && s.job.milliseconds<=250);
        s.grant=report[0]*s.job.milliseconds/1000;
        advance(RUN);
    } else if (cpu==0 && phase==RUN) {
#ifdef NATIVE
        if (f->r[8]==STEP) {
            f->r[0]=s.job.size|(s.router ? ROUTER_LOAD : 0);
            return f;
        }
        check(f->r[8]==READY);
#ifndef STORAGE
        if (!s.router) send_words(&s.job.ticket,1);
        else if (!f->r[0]) send_words(&f->r[0],1);
#endif
        if (!f->r[0]) {
            s.reply[0]=s.job.ticket;
            s.reply[1]=3; // loader rejection, no actor grant issued
#ifdef LIVE_ROUTER
            if (s.router) s.reply[1]=ROUTE_INVALID;
#endif
            s.reply[2]=s.reply[3]=s.reply[4]=0;
            s.reply[5]=s.grant;
            advance(SEND);
            return f;
        }
#endif
        return launch(f);
    } else if (cpu==3 && phase==SEND) {
#ifdef STORAGE
        storage_finish(f);
#else
        send_words(s.reply,6);
        advance(RECEIVE);
#endif
    }
    return f;
}
