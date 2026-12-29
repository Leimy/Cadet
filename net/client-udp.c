// Bind each request to a fresh source port. An old reply cannot fill
// the next request on this short-lived point-to-point link.
#include "channel.h"
#include "checksum.h"

#ifdef CADET_PAIRED
#include "paired.h"
#include "monocypher.h"
static Initiator client;
static u8 bootstrap[38];
#endif

long actor(const Startup *start) {
#ifdef CADET_PAIRED
    // Expose only the public identity to the private enrollment console.
    // Keep it beyond both ring cells on the UDP -> IPv4 reply page.
    _Static_assert(CAPACITY*sizeof(Cell)<=STRIDE-40,"no space for public identity");
    Credentials local_keys;
    const Credentials *keys=&local_keys;
    if (!station_mount(&local_keys,(const IdentityGrant *)(start+1))) {
        __atomic_store_n((u64 *)(BELOW_OUT+STRIDE-40),2,__ATOMIC_RELEASE);
        for (;;) cadet_wait();
    }
    copy((u8 *)(BELOW_OUT+STRIDE-32),identity_public(keys->local),32);
    __atomic_store_n((u64 *)(BELOW_OUT+STRIDE-40),1,__ATOMIC_RELEASE);
#else
    (void)start;
#endif
    Message m,body;
    u64 calls=0;
    unsigned local=40000,remote=0;
    for (u64 seq=1;;seq++) {
        receive_msg(BELOW_IN,seq,&m);
        u8 *p=m.bytes;
        if (m.len<8 || m.len>1488) __builtin_trap();
        if ((m.kind==ECHO || m.kind==UPPER || m.kind==SPACE) && m.len<=1480) {
            unsigned pseudo=17;
            for (unsigned i=0;i<8;i+=2) pseudo+=get(p+i);
            body.kind=m.kind;
            body.len=m.len-8;
            copy(body.bytes,p+8,body.len);
            ask(++calls,&body);
            if ((body.kind!=ECHO && body.kind!=UPPER && body.kind!=SPACE) || body.len>1472) __builtin_trap();
#ifdef CADET_PAIRED
            if (body.kind!=SPACE) __builtin_trap();
            remote=PAIRED_PORT;
            if (!client.session.ready) {
                if (body.len!=sizeof bootstrap) __builtin_trap();
                copy(bootstrap,body.bytes,sizeof bootstrap);
                if (!offer(&client,keys,body.bytes)) __builtin_trap();
                body.len=KEY_OFFER;
            } else if (!seal_record(&client.session,0,body.bytes,body.len)) __builtin_trap();
#else
            remote=body.kind==SPACE ? 7002 : body.kind==UPPER ? 7001 : 7000;
#endif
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
        } else if (m.kind==DATA && udp_length(p,m.len,1) &&
                   get(p+8)==remote && get(p+10)==local) {
            m.len-=16;
            copy(p,p+16,m.len);
#ifdef CADET_PAIRED
            if (!client.session.ready) {
                if (!confirm(&client,p,m.len)) __builtin_trap();
                copy(p,bootstrap,sizeof bootstrap);
                m.len=sizeof bootstrap;
            } else if (!open_record(&client.session,1,p,m.len)) __builtin_trap();
#endif
            ask(++calls,&m);
        } else drop_msg(&m);
        send_msg(BELOW_OUT,seq,&m);
    }
}
