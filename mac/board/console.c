// Trusted EL0 console driver, launched with the Console right. It owns
// three VirtIO queues. One descriptor per queue, one bounded stream.
#include <stdint.h>
#define C 0x400d0000UL
#define DMA (C+0x4000)
#define PHYS 0x70420000UL
#define RX (DMA+0x3000)
#define TX (DMA+0x7000)
#define B(a) (*(volatile uint8_t*)(uintptr_t)(a))
#define H(a) (*(volatile uint16_t*)(uintptr_t)(a))
#define W(a) (*(volatile uint32_t*)(uintptr_t)(a))
#define L(a) (*(volatile uint64_t*)(uintptr_t)(a))
#define fence() __asm__ volatile("dsb sy":::"memory")
static unsigned short head[3];
static uintptr_t door[3];
static uint32_t received,sent,window,forwarded,at,end,buffered;
static uint64_t cid;
static void require(int ok) { if (!ok) __builtin_trap(); }
static void post(unsigned q,uintptr_t p,unsigned len) {
    uintptr_t r=DMA+4096*q;
    L(r)=PHYS+(p-DMA); W(r+8)=len; W(r+12)=q==1?0:2;
    H(r+260+2*(head[q]%8))=0;
    fence(); H(r+258)=++head[q]; fence(); H(door[q])=q; fence();
}
static int ready(unsigned q) { return H(DMA+4096*q+514)==head[q]; }
static unsigned collect(unsigned q) {
    uintptr_t p=DMA+4096*q+516+8*((head[q]+7)%8);
    while(!ready(q)) {
        if(q==1) continue;
        // Clear INTx before the last check. Keel only supplies wait/wake.
        (void)B(C+4096); fence();
        if(!ready(q)) __asm__ volatile("mov x0,#0\nsvc #14":::"x0","x1","x2","x3","memory");
    }
    fence(); require(W(p)==0);
    return W(p+4);
}
static void send(unsigned op,unsigned length) {
    W(TX+24)=length; H(TX+30)=op; W(TX+40)=received;
    post(1,TX,44+length); collect(1);
}
static unsigned receive(void) {
    unsigned n=collect(0),op=H(RX+30);
    require(n>=44 && n<=16384 && L(RX)==2 && L(RX+8)==cid && W(RX+16)==9004 &&
            W(RX+20)==49152 && H(RX+28)==1 && W(RX+24)==n-44);
    window=W(RX+36); forwarded=W(RX+40);
    if(op==5 && n>44) { at=44;end=n; }
    else {
        require(n==44 && (op==2 || op==6 || op==7));
        post(0,RX,16384);
        if(op==7) send(6,0);
    }
    return op;
}
void uart_start(void) {
    B(C+20)=0; while(B(C+20)) {}
    B(C+20)=1; B(C+20)=3; W(C)=1; require(W(C+4)&1);
    W(C+8)=0; W(C+12)=0; W(C+8)=1; W(C+12)=1;
    B(C+20)=11; require(B(C+20)==11);
    cid=W(C+12288)|((uint64_t)W(C+12292)<<32);
    for(unsigned i=0;i<32768;i+=8)L(DMA+i)=0;
    for(unsigned q=0;q<3;q++) {
        H(C+22)=q; require(H(C+24)>=8); H(C+24)=8;
        unsigned d=H(C+30); require(d<1024); door[q]=C+8192+4*d;
        uintptr_t r=PHYS+4096*q;
        H(DMA+4096*q+256)=q==1;
        W(C+32)=r; W(C+36)=0; W(C+40)=r+256; W(C+44)=0;
        W(C+48)=r+512; W(C+52)=0; fence(); H(C+28)=1;
    }
    B(C+20)=15;
    post(2,DMA+0x2800,4); post(0,RX,16384);
    L(TX)=cid; L(TX+8)=2; W(TX+16)=49152; W(TX+20)=9004;
    H(TX+28)=1; W(TX+36)=16340; send(1,0);
    require(receive()==2);
}
uint64_t readable(void) { return at!=end; }
uint64_t arm_input(void) { return readable() || ready(0); }
uint64_t octet(void) {
    while(at==end) receive();
    unsigned byte=B(RX+at++);
    if(at==end) {
        received+=end-44;
        post(0,RX,16384);
        send(6,0);
    }
    return byte;
}
void transmit_word(uint64_t word) {
    require(buffered<=3800);
    for(int i=0;i<8;i++) B(TX+44+buffered++)=word>>(8*i);
    if(buffered!=8*L(0x40190000))return;
    if(window<sent-forwarded || window-(sent-forwarded)<buffered) {
        send(7,0);
        while(window<sent-forwarded || window-(sent-forwarded)<buffered) {
            require(at==end);
            receive();
        }
    }
    send(5,buffered); sent+=buffered; buffered=0;
}
