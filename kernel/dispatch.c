// Fixed-topology, single-flight EL1 core for the native guest.
// Only the trusted ingress endpoint can issue a grant. No payload
// pointers cross EL0/EL1. Phase changes publish the register messages.
#include "ipc.h"
#include "layout.h"
typedef unsigned long word;
typedef struct { word r[31],sp,pc,status; } frame;
extern frame vm_frame;
extern char vm_tables[];
extern word deposit(word,word), debit(word), finish_grant(void), report[];
extern _Noreturn void report_failure(word line);
#define check(p) do { if (!(p)) report_failure(__LINE__); } while (0)
enum { IDLE, OFFERED, LOADING, ACTIVE, COMPLETE };
static struct {
    word phase,epoch,grant,start,ticket,size,args[2],reads;
    word conditional,closed,begun,event;
    frame *scheduler;
    word reply[6];
} s __attribute__((section(".data.port")));
static void advance(word phase) {
    __atomic_store_n(&s.phase,phase,__ATOMIC_RELEASE);
}
static void notify(word event) {
    __atomic_store_n(&s.event,event,__ATOMIC_RELEASE);
}

#include "launch.inc"
#include "delegation.inc"

static frame *launch(frame *scheduler) {
    s.scheduler=scheduler;
    check(deposit(s.grant,++s.epoch)==s.grant);
    prepare(scheduler->r[0],s.conditional,s.ticket,s.grant);
    vm_frame.status=0x340;
    advance(ACTIVE);
    if (!s.conditional) notify(s.ticket);
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(s.start));
    asm volatile("msr cntv_cval_el0,%0; msr cntv_ctl_el0,%1; isb"
                 :: "r"(s.start+s.grant),"r"(1UL):"memory");
    return &vm_frame;
}
static frame *complete(frame *f,word now,word irq) {
    word id=0;
    if (irq) asm volatile("mrs %0,icc_iar1_el1":"=r"(id));
    asm volatile("msr cntv_ctl_el0,xzr; isb" ::: "memory");
    if (irq) {
        check(id==27);
        asm volatile("msr icc_eoir1_el1,%0; isb"::"r"(id));
    }
    word left=debit(now-s.start);
    check(finish_grant()==left);
    s.reply[0]=s.ticket;
    if (s.conditional) {
        commit(f,irq || !left);
        if (!s.begun) notify(~0UL);
    } else {
        s.reply[1]=irq || !left ? K_TIMEOUT : f->r[8]!=K_REPLY ? K_FAULT : K_OK;
        s.reply[2]=s.reply[1] ? 0 : f->r[0];
        s.reply[3]=s.reply[1] ? 0 : s.reads;
    }
    s.reply[4]=s.grant-left;
    s.reply[5]=left;
    advance(COMPLETE);
    return s.scheduler;
}
static frame *actor_call(frame *f,word now,word irq) {
    word root,esr;
    asm volatile("mrs %0,ttbr0_el1":"=r"(root));
    check(root==native_root && (root>>48)==(s.conditional ? 4 : 6));
    asm volatile("mrs %0,esr_el1":"=r"(esr));
    if (!irq && esr!=0x56000000) f->r[8]=0;
    if (!irq && f->r[0]==s.ticket && now-s.start<s.grant) {
        if (s.conditional && f->r[8]==K_BEGIN && !s.begun) {
            s.begun=1;
            notify(s.ticket);
            return f;
        }
        if (!s.conditional && f->r[8]==K_READ && (f->r[1]==1 || f->r[1]==2)) {
            word index=f->r[1]-1;
            s.reads|=1UL<<index;
            f->r[0]=s.args[index];
            return f;
        }
    }
    return complete(f,now,irq);
}

frame *handle(word cpu,frame *f,word now,word irq) {
    if (f==&vm_frame) {
        check(cpu==0);
        return actor_call(f,now,irq);
    }
    check(!irq && report[1]==1);
    word phase=__atomic_load_n(&s.phase,__ATOMIC_ACQUIRE);
    word op=f->r[8],arg=f->r[0];
    f->r[0]=0;
    if (cpu==1) {
        if (op==K_STOP && phase==IDLE) {
            register word off asm("x0")=0x84000008;
            asm volatile("hvc #0"::"r"(off):"memory");
        } else if (op==K_POST && phase==IDLE) {
            check(arg && arg!=~0UL && f->r[1] && f->r[1]<=250 &&
                  f->r[4] && f->r[4]<=FILE_LIMIT && f->r[5]<=1);
            s.ticket=arg;
            s.grant=f->r[1];
            s.args[0]=f->r[2];
            s.args[1]=f->r[3];
            s.size=f->r[4];
            s.conditional=f->r[5];
            s.reads=s.begun=0;
            __atomic_store_n(&s.closed,0,__ATOMIC_RELEASE);
            advance(OFFERED);
            f->r[0]=1;
        } else if (op==K_WITHDRAW && phase==ACTIVE) withdraw(arg,now);
    } else if (cpu==2 && op==K_OFFER && phase==OFFERED) {
        s.grant=report[0]*s.grant/1000;
        advance(LOADING);
    } else if (cpu==0 && phase==LOADING) {
        if (op==K_LOAD) f->r[0]=s.size|(s.conditional ? ALT_LOAD : 0);
        else if (op==K_READY) {
            if (arg) {
                f->r[0]=arg;
                return launch(f);
            }
            s.reply[0]=s.ticket;
            s.reply[1]=K_REJECTED;
            s.reply[2]=s.reply[3]=s.reply[4]=0;
            s.reply[5]=s.grant;
            notify(s.conditional ? ~0UL : s.ticket);
            advance(COMPLETE);
        }
    } else if (cpu==3) {
        if (op==K_CLOCK) f->r[0]=report[0];
        else if (op==K_EVENT) f->r[0]=__atomic_load_n(&s.event,__ATOMIC_ACQUIRE);
        else if (phase==COMPLETE && op==K_FETCH && arg<=6)
            f->r[0]=arg==6 ? s.conditional : s.reply[arg];
        else if (phase==COMPLETE && op==K_RELEASE) {
            notify(0);
            advance(IDLE);
        }
    }
    return f;
}
