// Fixed four-CPU experiment. The writer publishes a version and rate in
// one release store. Only CPU 0 owns the grant, saved VM frame and result.
#include "port.h"
typedef struct { word r[31],sp,pc,status; } frame;
extern frame vm_frame;
extern char vm_top[], worker[];
extern word deposit(word,word), debit(word), refund(void);
extern struct trace {
    word hz,initial,post,started,first,raw,irq,parked,pc,ack,progress,pending,
         refill,second,resume,spent,returned,discarded,version,total,calls,
         observed,seen,finished;
} report;
_Static_assert(sizeof report==24*8 && sizeof(frame)==272,"port layout");
static struct {
    word ready,input,offer,parked,wrote,checked,refuel,done,seen;
    word version,left,start,note;
    frame *scheduler;
} state __attribute__((section(".data.port")));
#define load(k) __atomic_load_n(&state.k,__ATOMIC_ACQUIRE)
#define publish(k,v) __atomic_store_n(&state.k,(v),__ATOMIC_RELEASE)
extern _Noreturn void report_failure(word line);
#define check(p) do { if (!(p)) report_failure(__LINE__); } while (0)
static inline word clock_now(void) {
    word t;
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(t));
    return t;
}
static frame *run(void) {
    check(state.left);
    state.start=clock_now();
    asm volatile("msr cntv_cval_el0,%0; msr cntv_ctl_el0,%1; isb"
                 :: "r"(state.start+state.left),"r"(1UL):"memory");
    return &vm_frame;
}
static frame *launch(word input) {
    state.version=input>>32;
    vm_frame.r[0]=(unsigned)input;
    return run();
}
static frame *stop(word now,word irq) {
    word id=0;
    if (irq) asm volatile("mrs %0,icc_iar1_el1":"=r"(id));
    asm volatile("msr cntv_ctl_el0,xzr; isb; msr cpacr_el1,xzr; isb" ::: "memory");
    if (!irq && vm_frame.r[8]==READY) {
        check(!state.start && vm_frame.r[1]==1);
        report.initial=vm_frame.r[0];
        publish(ready,1);
        return state.scheduler;
    }
    word elapsed=now-state.start, before=state.left;
    state.left=debit(elapsed);
    if (irq) {
        check(id==27);
        asm volatile("msr icc_eoir1_el1,%0; isb"::"r"(id));
        check(!load(parked) && !state.left && !refund());
        report.raw=elapsed;
        report.irq=id;
        report.pc=vm_frame.pc;
        report.parked=now;
        publish(parked,1);
        return state.scheduler;
    }
    check(vm_frame.r[8]==RESULT && state.left && load(refuel));
    report.spent+=before-state.left;
    word input=load(input);
    if ((input>>32)!=state.version) {
        // The old answer never becomes visible, even for one observation.
        report.discarded=vm_frame.r[0];
        return launch(input);
    }
    report.returned=refund();
    report.calls=vm_frame.r[1];
    report.version=state.version;
    report.total=vm_frame.r[0];
    report.finished=now;
    publish(done,1);
    return state.scheduler;
}
static frame *schedule(frame *f) {
    if (f->r[8]==BOOT) {
        state.scheduler=f;
        vm_frame.sp=(word)vm_top;
        vm_frame.pc=(word)worker;
        vm_frame.status=0x340;
        return &vm_frame;
    }
    check(f->r[8]==STEP);
    if (load(done)) return load(seen) ? 0 : f;
    if (!load(parked)) {
        word input=load(input), amount=load(offer);
        if (!input || !amount) return f;
        report.first=state.left=deposit(amount,1);
        report.started=clock_now();
        return launch(input);
    }
    word amount=load(refuel);
    if (!amount) return f;
    report.second=state.left=deposit(amount,2);
    report.resume=vm_frame.pc;
    return run(); // Never reseed the interrupted VM.
}
frame *handle(word cpu,frame *f,word now,word irq) {
    if (!irq) {
        word esr;
        asm volatile("mrs %0,esr_el1":"=r"(esr));
        check(esr==0x56000000);
    }
    if (f==&vm_frame) return stop(now,irq);
    check(!irq);
    if (!cpu) return schedule(f);
    word op=f->r[8],a=f->r[0],b=f->r[1];
    f->r[0]=0;
    if (cpu==1 && op==POST && load(ready) && !load(input)) {
        report.post=clock_now();
        publish(input,(2UL<<32)|a);
        f->r[0]=2; // Return immediately. No wait for computation or funding.
    } else if (cpu==1 && op==NOTE) {
        check(a==2 && b==state.note+1);
        word parked=load(parked);
        state.note=b; // Every write succeeds, including while CPU 0 runs.
        f->r[0]=parked ? 2 : 1;
    } else if (cpu==1 && op==POST && load(parked) && !load(wrote)) {
        check(b==2 && (load(input)>>32)==b);
        publish(input,((b+1)<<32)|a);
    } else if (cpu==1 && op==ACK && load(parked) && !load(wrote)) {
        check(a==2 && b==state.note);
        report.progress=b;
        report.ack=clock_now();
        publish(wrote,1);
        f->r[0]=1;
    } else if (cpu==2 && op==OFFER && b==1 && !load(offer)) {
        check(a==report.hz/500);
        publish(offer,a);
    } else if (cpu==2 && op==REFUEL && b==2 && load(wrote) && load(checked) && !load(refuel)) {
        check(a==report.hz/10);
        report.refill=clock_now();
        publish(refuel,a);
        f->r[0]=1;
    } else if (cpu==3 && op==OBSERVE) {
        if (load(done)) f->r[0]=(report.version<<32)|report.total;
        else if (load(parked)) f->r[0]=PENDING;
    } else if (cpu==3 && op==ACK && a==PENDING && load(parked)) {
        report.pending=clock_now();
        publish(checked,1);
    } else if (cpu==3 && op==ACK && load(done)) {
        report.observed=a;
        report.seen=b;
        publish(seen,1);
    }
    return f;
}
