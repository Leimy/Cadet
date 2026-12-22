// Keep the expected reply in this actor's private memory. A failed
// comparison never completes the outstanding application request.
#include "channel.h"

long actor(const Startup *start) {
    (void)start;
    Message m;
    u8 expected[1472];
    unsigned length=0;
    for (u64 seq=1;;seq++) {
        receive_msg(BELOW_IN,seq,&m);
        if ((m.kind==ECHO || m.kind==UPPER) && m.len<=sizeof expected) {
            length=m.len;
            for (unsigned i=0;i<length;i++) {
                u8 c=m.bytes[i];
                expected[i]=m.kind==UPPER && c>='a' && c<='z' ? c-32 : c;
            }
        } else if (m.kind==DATA && m.len==length) {
            for (unsigned i=0;i<length;i++)
                if (m.bytes[i]!=expected[i]) { drop_msg(&m); break; }
        } else drop_msg(&m);
        send_msg(BELOW_OUT,seq,&m);
    }
}
