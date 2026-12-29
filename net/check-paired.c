// Run the exact record code linked into both EL0 programs, with disposable
// deterministic fixtures. Model VM replacement by discarding endpoint state.
#include "paired.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void connect_pair(Initiator *c,Responder *s,uint8_t boot) {
    uint8_t packet[KEY_ACCEPT],seed[32]={boot};
    assert(offer(c,seed,packet));
    assert(accept_offer(s,packet,KEY_OFFER));
    assert(confirm(c,packet,KEY_ACCEPT));
    assert(!memcmp(c->session.request,s->session.request,32));
    assert(!memcmp(c->session.reply,s->session.reply,32));
    assert(memcmp(c->session.request,c->session.reply,32));
}

int main(void) {
    Initiator c={0};
    Responder s={.seed={1}};
    uint8_t body[1472]="CS1 0123456789abcdef0123456789abcdef merge fixture";
    uint8_t old[1472],reply[1472],p[1472],empty[32]={0};
    assert(!offer(&c,empty,p));
    connect_pair(&c,&s,2);
    memcpy(old,body,sizeof old);
    assert(seal_record(&c.session,0,old,sizeof old));
    assert(memcmp(old+37,body+37,13));
    memcpy(p,old,sizeof p);
    assert(open_record(&s.session,0,p,sizeof p));
    assert(!memcmp(p,body,sizeof p));
    assert(!open_record(&s.session,0,old,sizeof old));
    memcpy(reply,p,sizeof reply);
    assert(seal_record(&s.session,1,reply,sizeof reply));
    assert(!seal_record(&s.session,1,p,sizeof p));
    // Lose that reply, reboot just the client. The delayed request
    // and response have the right record number but the wrong keys.
    connect_pair(&c,&s,3);
    assert(!open_record(&s.session,0,old,sizeof old));
    memcpy(p,body,sizeof p);
    assert(seal_record(&c.session,0,p,sizeof p));
    assert(!open_record(&c.session,1,reply,sizeof reply));
    p[5]^=1;
    assert(!open_record(&s.session,0,p,sizeof p));
    p[5]^=1;
    assert(open_record(&s.session,0,p,sizeof p));
    assert(seal_record(&s.session,1,p,sizeof p));
    assert(open_record(&c.session,1,p,sizeof p));
    assert(!memcmp(p,body,sizeof p));
    // A replacement parent has lost its counter. Even an identical
    // client offer now results in different traffic keys.
    s=(Responder){.seed={4}};
    assert(!open_record(&s.session,0,old,sizeof old));
    connect_pair(&c,&s,2);
    assert(!open_record(&s.session,0,old,sizeof old));
    for (unsigned n=38;n<=1472;n++) {
        memcpy(p,body,n);
        assert(seal_record(&c.session,0,p,n));
        assert(open_record(&s.session,0,p,n));
        assert(!memcmp(p,body,n));
        p[37]='R';
        assert(seal_record(&s.session,1,p,n));
        assert(open_record(&c.session,1,p,n));
        assert(!memcmp(p,body,37) && p[37]=='R' && !memcmp(p+38,body+38,n-38));
    }
    c.session.count=UINT32_MAX;
    assert(!seal_record(&c.session,0,p,sizeof p));
    puts("PASS paired guest records, all MTU sizes, reboots, late packets and counter limit");
}
