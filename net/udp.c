// Transport. The fixed bindings give the service one local operation
// per port. Only the transport constructs port numbers and checksums.
#include "channel.h"
#include "checksum.h"

static unsigned udp_sum(const u8 *pair,const u8 *p,unsigned n) {
    unsigned pseudo=17+n;
    for (unsigned i=0;i<8;i+=2) pseudo+=get(pair+i);
    return finish_sum(p,n,pseudo);
}

static int datagram(Message *segment,unsigned *calls) {
    if (segment->kind!=DATA || segment->len<16 || segment->len>1488) return 0;
    u8 *pair=segment->bytes,*udp=pair+8;
    unsigned n=segment->len-8,src=get(udp),dst=get(udp+2);
    if (get(udp+4)!=n || !src || (get(udp+6) && udp_sum(pair,udp,n))) return 0;
    Message payload;
    if (dst==7000) payload.kind=ECHO;
    else if (dst==7001) payload.kind=UPPER;
    else return 0;
    payload.len=n-8;
    copy(payload.bytes,udp+8,payload.len);
    ask(++*calls,&payload);
    if (payload.kind!=DATA || payload.len>1472) return 0;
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
    (void)start;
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
