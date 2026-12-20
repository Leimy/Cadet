// This actor sees just an operation and up to 1472 bytes of data.
#include "channel.h"

long actor(const Startup *start) {
    (void)start;
    Message m;
    unsigned received=0,replies=0;
    for (;;) {
        receive_msg(BELOW_IN,received+1,&m);
        if (m.kind==CLOSE) {
            send_msg(BELOW_OUT,received+1,&m);
            return counts(received,replies);
        }
        if ((m.kind==ECHO || m.kind==UPPER) && m.len<=1472) {
            if (m.kind==UPPER)
                for (unsigned i=0;i<m.len;i++)
                    if (m.bytes[i]>='a' && m.bytes[i]<='z') m.bytes[i]-='a'-'A';
            m.kind=DATA;
            replies++;
        } else drop_msg(&m);
        send_msg(BELOW_OUT,++received,&m);
    }
}
