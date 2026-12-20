// Link and internet layer. UDP receives the address pair and the IP
// payload, without Ethernet headers, options, fragments or padding.
#include "channel.h"
#include "ethernet.h"

long actor(const Startup *start) {
    (void)start;
    Message frame,segment;
    unsigned received=0,replies=0,up=0;
    for (;;) {
        receive_msg(BELOW_IN,received+1,&frame);
        if (frame.kind==CLOSE) {
            close_link(up+1);
            send_msg(BELOW_OUT,received+1,&frame);
            return counts(received,replies);
        }
        received++;
        u8 *p=frame.bytes;
        unsigned size=frame.kind==DATA ? validate(p,frame.len,1) : 0;
        if (size && get(p+12)==0x800 && p[23]==17) {
            segment.kind=DATA;
            segment.len=size-26;
            copy(segment.bytes,p+26,segment.len);
            ask(++up,&segment);
            if (segment.kind!=DATA || segment.len<8 || segment.len>1480) size=0;
            else {
                copy(p+34,segment.bytes,segment.len);
                size=34+segment.len;
            }
        }
        if (size) {
            frame.len=respond(p,size);
            replies++;
        } else drop_msg(&frame);
        send_msg(BELOW_OUT,received,&frame);
    }
}
