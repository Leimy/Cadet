// Transport. The fixed bindings give the service one local operation
// per port. Only the transport constructs port numbers and checksums.
#include "channel.h"
#include "checksum.h"

#ifdef CADET_PAIRED
#include "paired.h"
static Responder server;
#endif

static unsigned udp_sum(const u8 *pair,const u8 *p,unsigned n) {
    unsigned pseudo=17+n;
    for (unsigned i=0;i<8;i+=2) pseudo+=get(pair+i);
    return finish_sum(p,n,pseudo);
}

static int datagram(Message *segment,unsigned *calls) {
    unsigned n=segment->kind==DATA ? udp_length(segment->bytes,segment->len,0) : 0;
    if (!n) return 0;
    u8 *pair=segment->bytes,*udp=pair+8;
    unsigned src=get(udp),dst=get(udp+2);
    Message payload;
    if (dst==7000) payload.kind=ECHO;
    else if (dst==7001) payload.kind=UPPER;
    else if (dst==7002 && get(udp+6)) payload.kind=SPACE;
#ifdef CADET_PAIRED
    else if (dst==PAIRED_PORT && get(udp+6)) payload.kind=SPACE;
#endif
    else return 0;
    payload.len=n-8;
    copy(payload.bytes,udp+8,payload.len);
#ifdef CADET_PAIRED
    if (dst==PAIRED_PORT && payload.len==KEY_OFFER && payload.bytes[0]=='C') {
        if (!accept_offer(&server,payload.bytes,payload.len)) {
            // Complete the private NIC turn even on a refused connection.
            // No service call, no session, no reflection of the offer.
            for (unsigned i=0;i<KEY_ACCEPT;i++) payload.bytes[i]=0;
            copy(payload.bytes,(const u8 *)"CK2-",4);
        }
        payload.len=KEY_ACCEPT;
    } else
#endif
    {
#ifdef CADET_PAIRED
        if (dst==PAIRED_PORT && !accept_record(&server,payload.bytes,payload.len)) return 0;
#endif
        ask(++*calls,&payload);
        if (payload.kind!=DATA || payload.len>1472) return 0;
#ifdef CADET_PAIRED
        if (dst==PAIRED_PORT && !seal_record(&server.session,1,payload.bytes,payload.len)) return 0;
#endif
    }
    // The pseudo-header sum is unchanged by swapping the two addresses.
    // Keep the addresses until the checksum has been computed.
    n=8+payload.len;
    put(udp,dst);
    put(udp+2,src);
    put(udp+4,n);
    put(udp+6,0);
    copy(udp+8,payload.bytes,payload.len);
    unsigned check=udp_sum(pair,udp,n);
    put(udp+6,check ? check : 0xffff);
    copy(pair,udp,n);
    segment->len=n;
    return 1;
}

long actor(const Startup *start) {
#ifdef CADET_PAIRED
    const IdentityGrant *grant=(const IdentityGrant *)(start+1);
    if (grant->attached && !station_mount(&server.keys,grant)) __builtin_trap();
#else
    (void)start;
#endif
    Message m;
    unsigned received=0,replies=0,calls=0;
    for (;;) {
        receive_msg(BELOW_IN,received+1,&m);
        if (m.kind==CLOSE) {
            close_link(calls+1);
            send_msg(BELOW_OUT,received+1,&m);
            return counts(received,replies);
        }
        if (datagram(&m,&calls)) replies++;
        else drop_msg(&m);
        send_msg(BELOW_OUT,++received,&m);
    }
}
