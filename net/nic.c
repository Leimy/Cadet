// Device owner. Drain two interrupt-driven split rings and copy complete Ethernet frames
// across a two-credit link. No DMA page is shared with a protocol actor.
#include "stack.h"
#define BAR NIC_BAR
#define POOL_VA NIC_POOL
#include "channel.h"
static void require(int ok,u64 code) {
    if (!ok) cadet_reply(-(long)code);
}
#include "virtqueue.h"

long actor(const Startup *start) {
    (void)start;
    negotiate();
    unsigned rx=setup(0),tx=setup(1);
    volatile struct queue *in=queue(0),*out=queue(1);
    in->flags=out->flags=0; // request both RX and TX completions
    for (unsigned i=0;i<DATA_PAGES;i++) post(in,i,dma(buffer(i)),BUFFER,1);
    wr8(BAR+20,15);
    kick(rx,0);
    ReplyPage *reply=(ReplyPage *)LINK_UP;
    __atomic_store_n(&reply->up,1,__ATOMIC_RELEASE);
    unsigned received=0,completed=0,sent=0;
    unsigned pending[CAPACITY];
    Message m;
    int transmitting=0;
    for (;;) {
        // Read-to-clear INTx *before* inspecting the rings. A completion
        // races either into this drain or into another latched wakeup.
        (void)REG8(BAR+0x1000);
        barrier();
        cadet_rearm();
        if (transmitting && out->used!=(u16)sent) {
            barrier();
            require(out->done[sent%N].id==0,14);
            sent++;
            transmitting=0;
            unsigned id=pending[completed%CAPACITY];
            post(in,id,dma(buffer(id)),BUFFER,1);
            kick(rx,0);
            completed++;
        }
        while ((u16)received!=in->used && received-completed<CAPACITY) {
            barrier();
            struct used item=in->done[received%N];
            require(item.id<DATA_PAGES && item.len>=HEADER && item.len<=BUFFER,13);
            pending[received%CAPACITY]=item.id;
            m.kind=DATA;
            m.len=item.len-HEADER;
            if (m.len>MAX_FRAME) drop_msg(&m);
            for (unsigned k=0;k<m.len;k++) m.bytes[k]=buffer(item.id)[HEADER+k];
            __atomic_store_n(&reply->received,received+1,__ATOMIC_RELEASE);
            send_msg(ABOVE_OUT,++received,&m);
        }
        if (!transmitting && completed<received && try_msg(ABOVE_IN,completed+1,&m)) {
            unsigned id=pending[completed%CAPACITY];
            u8 *buf=buffer(id);
            if (m.kind==DATA && m.len>=60) {
                for (unsigned k=0;k<HEADER;k++) buf[k]=0;
                for (unsigned k=0;k<m.len;k++) buf[HEADER+k]=m.bytes[k];
                post(out,0,dma(buf),HEADER+m.len,0);
                kick(tx,1);
                transmitting=1;
            } else {
                post(in,id,dma(buf),BUFFER,1);
                kick(rx,0);
                completed++;
            }
            continue;
        }
        __atomic_store_n(&reply->frames,completed,__ATOMIC_RELEASE);
        if (completed==received && __atomic_load_n((u64 *)LINK_STOP,__ATOMIC_ACQUIRE)) break;
        cadet_wait();
    }
    close_link(received+1);
    wr8(BAR+20,0);
    while (REG8(BAR+20)) {}
    return counts(received,sent);
}
