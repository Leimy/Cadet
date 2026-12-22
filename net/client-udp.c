// Bind each request to a fresh source port. An old reply cannot fill
// the next request on this short-lived point-to-point link.
#include "channel.h"
#include "checksum.h"

long actor(const Startup *start) {
    (void)start;
    Message m,body;
    u64 calls=0;
    unsigned local=40000,remote=0;
    for (u64 seq=1;;seq++) {
        receive_msg(BELOW_IN,seq,&m);
        u8 *p=m.bytes;
        if (m.len<8 || m.len>1488) __builtin_trap();
        unsigned pseudo=17;
        for (unsigned i=0;i<8;i+=2) pseudo+=get(p+i);
        if ((m.kind==ECHO || m.kind==UPPER) && m.len<=1480) {
            body.kind=m.kind;
            body.len=m.len-8;
            copy(body.bytes,p+8,body.len);
            ask(++calls,&body);
            if ((body.kind!=ECHO && body.kind!=UPPER) || body.len>1472) __builtin_trap();
            remote=body.kind==UPPER ? 7001 : 7000;
            local=local==59999 ? 40000 : local+1;
            m.kind=DATA;
            m.len=body.len+8;
            put(p,local);
            put(p+2,remote);
            put(p+4,m.len);
            put(p+6,0);
            copy(p+8,body.bytes,body.len);
            unsigned c=finish_sum(p,m.len,pseudo+m.len);
            put(p+6,c ? c : 0xffff);
        } else if (m.kind==DATA && m.len>=16 && get(p+8)==remote && get(p+10)==local &&
                   get(p+12)==m.len-8 && get(p+14) &&
                   !finish_sum(p+8,m.len-8,pseudo+m.len-8)) {
            m.len-=16;
            copy(p,p+16,m.len);
            ask(++calls,&m);
        } else drop_msg(&m);
        send_msg(BELOW_OUT,seq,&m);
    }
}
