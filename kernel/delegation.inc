// A conditional IPC within one context. The issuer can withdraw concurrently
// with completion. Zero denotes live, ~0 denotes consumed. Any other
// value is the timestamp at which the issuer requested withdrawal.
static void withdraw(context *s,word ticket,word now) {
    if (ticket!=s->ticket || !s->conditional) return;
    word live=0;
    __atomic_compare_exchange_n(&s->closed,&live,now,0,__ATOMIC_ACQ_REL,__ATOMIC_ACQUIRE);
}

static void commit(context *s,frame *f,word expired) {
    word closed=__atomic_exchange_n(&s->closed,~0UL,__ATOMIC_ACQ_REL);
    s->reply[2]=0;
    s->reply[3]=closed && closed>=s->start ? closed-s->start : 0;
    if (expired) s->reply[1]=K_TIMEOUT;
    else if (!s->begun || f->r[8]!=K_COMMIT || f->r[0]!=s->ticket) s->reply[1]=K_FAULT;
    else if (closed) s->reply[1]=K_REVOKED;
    else if (!s->args[0] || s->args[0]>s->args[1]) s->reply[1]=K_DENY;
    else {
        s->reply[1]=K_ALLOW;
        s->reply[2]=s->args[0];
    }
}
