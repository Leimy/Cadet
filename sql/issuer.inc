// Trusted guest EL0. The only path from an account to K_RENEW is a
// committed reply on the private lane. Ordinary SQL has its own sequence.
#include "../sql/book.h"
static word billed_slot(word i) { return STACK_SLOT(i ? 1 : 3); }
static void renew(word slot,word ticks) {
    if (!invoke(K_RENEW,slot,ticks)) __builtin_trap();
    invoke(K_YIELD,slot+1,0);
}
static void machine_start(word hz) {
    // A bounded, non-transferable machine contribution to each service.
    renew(STACK_SLOT(0),hz/4);
    renew(STACK_SLOT(2),hz/4);
}

static const BookReply *post_account(word *base) {
    const word *answer=(const word *)(LINK_UP+2048);
    word seq=base[0]+1;
    __atomic_store_n(base,seq,__ATOMIC_RELEASE);
    invoke(K_SIGNAL,0,0);
    static const BookReply empty={.status=B_EMPTY};
    const BookReply *r=(const BookReply *)(answer+4);
    while (__atomic_load_n(answer+1,__ATOMIC_ACQUIRE)!=seq) {
        if (invoke(K_BALANCE,STACK_SLOT(0),0)==K_EMPTY ||
            invoke(K_BALANCE,STACK_SLOT(2),0)==K_EMPTY) {
            r=&empty;  // No uncommitted or late grant may be installed.
            break;
        }
        invoke(K_YIELD,0,0);
    }
    return r;
}

static void account(int closing) {
    word *base=(word *)(LINK_STOP+2048);
    BookRequest *q=(BookRequest *)(base+3);
    BookCommand *c=&q->command;
    q->claim=0;
    if (closing) c->slot=BOOK_CLOSE;
    else {
        receive(c,sizeof *c);
        if (loan_command(c->slot)) receive(&q->loan,sizeof q->loan);
        else if (grant_command(c->slot)) receive(&q->grant,sizeof q->grant);
        else if (c->slot<2) {
            // Legacy commands always identify epoch one.
            q->grant.epoch=1;
            q->grant.target=c->slot;
            q->grant.ticket[0]=q->grant.ticket[40]=0;
        } else if (c->slot==BOOK_KILL) retire_client(1);
        else if (c->slot!=BOOK_DEPOSIT && c->slot!=BOOK_BALANCE && c->slot!=BOOK_ACCOUNTS) __builtin_trap();
    }
    q->hz=state->hz;
    q->retired=invoke(K_FETCH,billed_slot(1),0)!=0;
    for (unsigned i=0;i<2;i++)
        q->left[i]=(closing || (i==1 && q->retired)) ? invoke(K_FETCH,billed_slot(i),5) : invoke(K_BALANCE,billed_slot(i),0);

    const BookReply *r=post_account(base);
    if (r->status==B_PREPARED) {
        word i=q->grant.target;
        if (!r->id || i>1 || !c->ms || c->ms>250 || q->left[i]!=K_EMPTY ||
            (c->slot>1 && c->slot!=BOOK_DIRECT && c->slot!=BOOK_GIVE)) __builtin_trap();
#if defined(GRANT_BARRIER)
        // Test image only. Report the exact durable boundary and return
        // without issuing any ticks. The harness kills this guest.
        if (i==1) {
            send_words((const word *)r,sizeof *r/sizeof(word));
            return;
        }
#endif
        q->claim=r->id;
        r=post_account(base);
        if (r->status==B_FUNDED) {
            if (r->id!=q->claim) __builtin_trap();
#if defined(GRANT_BARRIER)
            static const BookReply stopped={.status=B_CLAIMED};
            r=&stopped;
#else
            renew(billed_slot(i),q->hz*c->ms/1000);
#endif
        }
    }
    send_words((const word *)r,sizeof *r/sizeof(word));
}
