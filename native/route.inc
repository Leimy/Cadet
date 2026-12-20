// One kernel-owned permit per attempt. CPU 1 can withdraw it while
// the supervisor continues on CPU 0. Zero = live, ~0 = finished, any
// other value records the clock tick of withdrawal.
static struct {
    word closed, proposed;
} route __attribute__((section(".data.port")));

static word approved_choice(void) {
    const RouteNames *names=(const RouteNames *)s.job.chunk;
    word n=0;
    while (n<sizeof names->target && names->target[n]) n++;
    if (!n || n==sizeof names->target) return 0;
    word start=0,choice=1;
    for (word i=0;i<sizeof names->allowed;i++) {
        char c=names->allowed[i];
        if (c && c!='_') continue;
        if (i-start==n) {
            word k=0;
            while (k<n && names->target[k]==names->allowed[start+k]) k++;
            if (k==n) return choice;
        }
        if (!c) break;
        start=i+1;
        choice++;
    }
    return 0;
}

// CPU 1 consumes exactly one terminal byte, even if the timer or a fault
// won. The bridge sends it on withdrawal or upon receiving the receipt.
static void route_control(void) {
    unsigned char withdraw;
    receive(&withdraw,1);
    if (withdraw) {
        word now,live=0;
        asm volatile("isb; mrs %0,cntvct_el0":"=r"(now));
        __atomic_compare_exchange_n(&route.closed,&live,now,0,__ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE);
    }
}

// Called only from the loaded supervisor's frame, under its own root.
static int propose(frame *f) {
    if (f->r[8]!=PROPOSE_WORK || f->r[0]!=s.job.ticket || route.proposed) return 0;
    route.proposed=1;
    send_words(&s.job.ticket,1);
    return 1;
}

static void decide(frame *f,word left,word irq) {
    word closed=__atomic_exchange_n(&route.closed,~0UL,__ATOMIC_ACQ_REL);
    s.reply[2]=0;
    s.reply[3]=closed && closed>=s.start ? closed-s.start : 0;
    if (!route.proposed) send_words(&s.reply[2],1); // no running acknowledgement
    if (irq || !left) s.reply[1]=ROUTE_EXHAUSTED;
    else if (!route.proposed || f->r[8]!=COMMIT_WORK || f->r[0]!=s.job.ticket)
        s.reply[1]=ROUTE_FAULT;
    else if (closed) s.reply[1]=ROUTE_REVOKED;
    else {
        s.reply[2]=approved_choice();
        s.reply[1]=s.reply[2] ? ROUTE_ALLOWED : ROUTE_DENIED;
    }
}
