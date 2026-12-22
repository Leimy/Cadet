// Boot-only QEMU virt platform, linked exclusively into stack.img.
// No network code runs here after the MMU is enabled.
#include "../kernel/layout.h"
#include "../kernel/notify.h"
#include "route.h"
#include "net.h"
#include "stack.h"

#define GIC 0x08000000UL
#define NIC_IRQ 36
#define UART_IRQ 33
extern u64 uart_l2[];
#define PCI 0x3f008000UL
#define SMMU 0x09050000UL
#define DMA_POOL 0x40400000UL
#define dma_tables ((u64 *)0x40408000UL)
#define streams ((u64 *)0x4040b000UL)
#define events ((volatile u64 *)0x4040c000UL)
#define commands ((u64 *)0x4040d000UL)
#define STATUS 0x4040e000UL
#define LINKS  0x40410000UL

extern void __real_map_policy(u64 *,u64);
extern u64 tables[],report[];
extern _Noreturn void report_failure(u64);
static void check(int ok,u64 code) { if (!ok) report_failure(code); }
#include "device.inc"

#define RW (0x743UL | (1UL<<11) | (3UL<<53)) // EL0, nG, PXN + UXN
#define READ_ONLY (1UL<<7)
#define MMIO (1UL<<2)
static void grant(u64 *root,u64 va,u64 pa,u64 extra) {
    u64 *entry=root+1024+((va>>12)&511);
    check(!*entry,0x701);
    *entry=pa|RW|extra;
}

void __wrap_map_policy(u64 *first,u64 base) {
    __real_map_policy(first,base);
    check(report[1]==1,0x702);
    // The one-shot launcher loads exactly one ELF into each of these roots.
    _Static_assert(ACTOR_ID(0)==6 && ACTOR_ID(1)==4 && ACTOR_ID(2)==8 &&
                   ACTOR_ID(3)==10 && MEMBERS==4,"boot manifest changed");
    u64 *const actors[]={first,tables+9*512,(u64 *)EXTRA_ROOT(8),(u64 *)EXTRA_ROOT(10)};
    // EL1 alone can mask and unmask the peripheral interrupts.
    check(!uart_l2[GIC>>21],0x705);
    uart_l2[GIC>>21]=GIC|0x0060000000000705UL;
    notices.distributor=GIC;
    notices.lines[K_ACTOR_LINE].id=NIC_IRQ;
    notices.lines[K_ACTOR_LINE].owner=1; // one-based driver slot
    notices.lines[K_ISSUER_LINE].id=UART_IRQ;
    for (unsigned k=0;k<K_LINES;k++) {
        unsigned id=notices.lines[k].id;
        wr32(GIC+0x84,REG32(GIC+0x84)|(1u<<(id-32)));
        wr8(GIC+0x400+id,0xc0); // below the virtual timer's priority
        wr64(GIC+0x6000+id*8,0);
    }
    pci_prepare();
    protect_dma(1);
    check(dma_tables[0]==(u64)(dma_tables+512)+3 &&
          dma_tables[513]==(u64)(dma_tables+1024)+3,0x703);
    for (unsigned p=0;p<8;p++) {
        u64 pa=DMA_POOL+p*STRIDE;
        check(dma_tables[1024+p]==(pa|0x7ff),0x704);
        grant(actors[0],NIC_POOL+p*STRIDE,pa,0);
    }
    for (unsigned p=0;p<4;p++) grant(actors[0],NIC_BAR+p*STRIDE,BAR+p*STRIDE,MMIO);
    *(u64 *)STATUS=0;
    *((u64 *)STATUS+1)=0;
    *(u64 *)(STATUS+STRIDE)=0;
    grant(tables,LINK_STOP,STATUS+STRIDE,0);
    grant(actors[0],LINK_STOP,STATUS+STRIDE,READ_ONLY);
    grant(actors[0],LINK_UP,STATUS,0);
    grant(tables,LINK_UP,STATUS,READ_ONLY);
    // The native schedule starts with six pages. Only the dispatcher
    // and launcher can see the extended interval records.
    _Static_assert(SCHEDULE_PAGES==26,"update the board memory reservation");
    for (unsigned i=6;i<SCHEDULE_PAGES;i++) {
        u64 pa=0x40416000UL+(i-6)*STRIDE;
        for (unsigned j=0;j<STRIDE/8;j++) ((u64 *)pa)[j]=0;
        grant(tables,POLICY_PAGE+i*STRIDE,pa,0);
        grant(tables+3*512,POLICY_PAGE+i*STRIDE,pa,0);
    }
    for (unsigned i=0;i<MEMBERS-1;i++) {
        notices.bell[i].peer[1]=i+2;
        notices.bell[i+1].peer[0]=i+1;
        u64 up=LINKS+2*i*STRIDE,down=up+STRIDE;
        for (unsigned j=0;j<STRIDE/8;j++) {
            ((u64 *)up)[j]=0;
            ((u64 *)down)[j]=0;
        }
        grant(actors[i],ABOVE_OUT,up,0);
        grant(actors[i+1],BELOW_IN,up,READ_ONLY);
        grant(actors[i+1],BELOW_OUT,down,0);
        grant(actors[i],ABOVE_IN,down,READ_ONLY);
    }
    barrier();
    wr16(PCI+4,0x006);  // INTx, memory and bus mastering enabled
    barrier();
}
