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

static void account(int closing) {
    word *base=(word *)(LINK_STOP+2048);
    const word *answer=(const word *)(LINK_UP+2048);
    BookRequest *q=(BookRequest *)(base+3);
    BookCommand *c=&q->command;
    if (closing) c->slot=BOOK_CLOSE;
    else {
        receive(c,sizeof *c);
        if (loan_command(c->slot)) receive(&q->loan,sizeof q->loan);
        else if (c->slot==BOOK_KILL) retire_client(1);
        else if (c->slot>1 && c->slot!=BOOK_DEPOSIT && c->slot!=BOOK_BALANCE) __builtin_trap();
    }
    q->hz=state->hz;
    q->retired=invoke(K_FETCH,billed_slot(1),0)!=0;
    for (unsigned i=0;i<2;i++)
        q->left[i]=(closing || (i==1 && q->retired)) ? invoke(K_FETCH,billed_slot(i),5) : invoke(K_BALANCE,billed_slot(i),0);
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
    if (r->status==B_FUNDED) {
        if (c->slot>1 || !c->ms || c->ms>250 || q->left[c->slot]!=K_EMPTY) __builtin_trap();
        renew(billed_slot(c->slot),q->hz*c->ms/1000);
    }
    send_words((const word *)r,sizeof *r/sizeof(word));
}
