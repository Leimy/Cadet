// Live native guest only. CPU 1 owns issue and withdrawal. CPU 3 holds
// just an epoch in EL0. Only Keel can see the names or commit a choice.
// The phase transitions serialize withdrawal before the final SVC.
static struct {
    word epoch, valid, withdraw;
} route __attribute__((section(".data.port")));

extern word tables[];
static word address_space(word expected) {
    word root;
    asm volatile("mrs %0,ttbr0_el1":"=r"(root));
    return (root&0xffffffffffffUL)==expected ? root>>48 : 0;
}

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

static void route_start(void) {
    check(s.job.size==sizeof(RouteNames) && route.epoch!=~0UL);
    receive(s.job.chunk,sizeof(RouteNames));
    route.valid=++route.epoch;
    advance(ISSUED);
}

static void route_finish(void) {
    RouteFinish command;
    receive(&command,sizeof command);
    // No approval for a late, mismatched or unknown command.
    route.withdraw=command.revoke || command.epoch!=route.epoch;
    // Require a new EL0 call from CPU 3 after the serial command arrives.
    // CPU 1 withdraws authority while that supervisor invocation is live.
    advance(RESUMING);
}

static void routing(frame *f,word phase) {
    word op=f->r[8], ticket=f->r[0], asid=address_space((word)(tables+2*3*512));
    f->r[0]=0;
    if (asid!=3) return;
    if (phase==ISSUED && op==OBSERVE) {
        f->r[0]=route.epoch;
    } else if (phase==ISSUED && op==PROPOSE_WORK && ticket==route.valid) {
        // The actor has entered EL0 and proposed a work redirect. Acknowledge
        // before waiting for the operator, never after the final check.
        word reply[]={ticket,ROUTE_RUNNING,asid,0};
        send_words(reply,4);
        advance(PROPOSED);
    } else if (phase==RESUMING && op==WAIT_WORK && ticket==route.epoch) {
        advance(ACTIVE);
    } else if (phase==RELEASED && op==WAIT_WORK) {
        f->r[0]=1;
    } else if (phase==RELEASED && op==COMMIT_WORK) {
        word choice=0,status=ROUTE_REVOKED;
        if (ticket && ticket==route.valid) {
            choice=approved_choice();
            status=choice ? ROUTE_ALLOWED : ROUTE_DENIED;
        }
        route.valid=0; // consume exactly once
        word reply[]={route.epoch,status,asid,choice};
        send_words(reply,4);
        advance(RECEIVE);
    }
}
