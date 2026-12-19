#include "net.h"
#define N 8
#define HEADER 12u
#define BUFFER 2048u
struct desc { u64 addr; u32 len; u16 flags, next; };
struct used { u32 id, len; };
struct queue {
    struct desc desc[N];
    u16 flags, avail, ring[N], used_event;
    u16 pad;
    u16 device_flags, used;
    struct used done[N];
    u16 avail_event;
};
_Static_assert(__builtin_offsetof(struct queue,device_flags)%4==0,"used ring alignment");
_Static_assert(sizeof(struct queue)<4096,"one page per ring");

static u64 call(u64 op,u64 a,u64 b,u64 c,u64 d) {
    register u64 x0 asm("x0")=a,x1 asm("x1")=b,x2 asm("x2")=c,x3 asm("x3")=d,x8 asm("x8")=op;
    asm volatile("svc #0":"+r"(x0):"r"(x1),"r"(x2),"r"(x3),"r"(x8):"memory");
    return x0;
}
static void trace(u64 value) { call(LOG,value,0,0,0); }
static void require(int good,u64 code) { if (!good) call(0,code,0,0,0); }
static void probe(u64 address) {
    asm volatile("ldr wzr,[%0]"::"r"(address):"memory");
}
static u64 dma(const volatile void *p) { return IOVA+((u64)p-(u64)pool); }
static volatile struct queue *queue(unsigned index) {
    return (volatile struct queue *)(pool+index*4096);
}
static inline u8 *buffer(unsigned id) { return pool+8192+id*BUFFER; }
static unsigned setup(unsigned index) {
    volatile struct queue *q=queue(index);
    wr16(BAR+22,index);
    require(REG16(BAR+24)>=N,10+index);
    wr16(BAR+24,N);
    wr64(BAR+32,dma(q->desc));
    wr64(BAR+40,dma(&q->flags));
    wr64(BAR+48,dma(&q->device_flags));
    unsigned offset=REG16(BAR+30)*4;
    require(offset<4096,12);
    barrier();
    wr16(BAR+28,1);
    return offset;
}
static void post(volatile struct queue *q,u16 id,u64 address,unsigned size,int receive) {
    q->desc[id].addr=address;
    q->desc[id].len=size;
    q->desc[id].flags=receive?2:0;
    u16 a=q->avail;
    q->ring[a%N]=id;
    barrier();
    q->avail=a+1;
    barrier();
}
static void kick(unsigned offset,u16 index) {
    wr16(BAR+0x3000+offset,index);
    barrier();
}
static inline void acknowledge(void) {
    (void)REG8(BAR+0x1000);  // INTx read-to-clear
    barrier();
    call(NOTIFY,3,1,1,0);
}
static void retire(unsigned fault) {
    require(call(REVOKE,1,1,0,0),20);
    probe(BAR);
    probe((u64)pool);
    require(!call(BIND,1,2,3,1),21);
    require(!call(NOTIFY,3,1,0,0),22);
    call(FINISH,fault,0,0,0);
    for (;;) {}
}
void driver(void) {
    probe(BAR);
    probe((u64)pool);
    require(!call(BIND,4,2,3,1),1);
    require(!call(BIND,1,4,3,1),2);
    require(!call(BIND,1,2,3,0),3);
    require(call(BIND,1,2,3,1),4);
    require(!call(NOTIFY,2,1,0,0),5);
    require(!call(REVOKE,2,1,0,0),23);
    require(!call(REVOKE,1,0,0,0),24);
    probe(PROTECTED);
    wr8(BAR+20,0);
    while (REG8(BAR+20)) {}
    wr8(BAR+20,1);
    wr8(BAR+20,3);
    wr32(BAR,0);
    require(REG32(BAR+4)&32,6);
    wr32(BAR+8,0);
    wr32(BAR+12,32);         // VIRTIO_NET_F_MAC
    wr32(BAR,1);
    require((REG32(BAR+4)&3)==3,7);
    wr32(BAR+8,1);
    wr32(BAR+12,3);          // VERSION_1 and ACCESS_PLATFORM
    wr8(BAR+20,11);
    require(REG8(BAR+20)==11,8);
    for (unsigned i=0;i<6;i++) require(REG8(BAR+0x2000+i)==(u8)(0x525400cade01UL>>(40-8*i)),9);
    for (unsigned i=0;i<8*4096;i++) pool[i]=0;
    unsigned rx=setup(0),tx=setup(1);
    volatile struct queue *in=queue(0),*out=queue(1);
#ifdef fence
    // An access-control test against a dedicated, disposable EL1 guard page.
    (void)tx; (void)out;
    post(in,0,PROTECTED,BUFFER,1);
#else
    for (u16 i=0;i<N;i++) post(in,i,dma(buffer(i)),BUFFER,1);
#endif
    wr8(BAR+20,15);
    kick(rx,0);
    trace(0xcade);
#ifdef fence
    while (!call(FAULT,0,0,0,0)) {}
    retire(1);
#else
    u16 received=0, sent=0;
    u64 irq=0;
    while (sent<13) {
        // Wait for a new GIC notification, then drain the used ring.
        u64 seen=call(NOTIFY,3,1,0,0);
        if (seen==irq) continue;
        irq=seen;
        acknowledge();
        while (received!=in->used) {
            barrier();
            struct used done=in->done[received%N];
            require(done.id<N && done.len>=HEADER && done.len<=BUFFER,13);
            u8 *frame=buffer(done.id),*reply=buffer(N);
            int size=answer(frame+HEADER,done.len-HEADER,reply+HEADER);
            received++;
            post(in,done.id,dma(frame),BUFFER,1);
            kick(rx,0);
            if (size<=0) continue;
            require((unsigned)size<=BUFFER-HEADER,14);
            post(out,0,dma(reply),HEADER+size,0);
            kick(tx,1);
            while (out->used==sent) {}
            barrier();
            require(out->done[sent%N].id==0,15);
            sent++;
        }
    }
    trace(((u64)received<<32)|sent);
    retire(0);
#endif
}
