// Fixed single-core QEMU virt machine. EL1 owns PCI config, GIC and SMMU.
// No packet parsing, queue addresses or VirtIO feature negotiation here.
#include "net.h"
#define PCI 0x3f008000UL           // ECAM 00:01.0, stream ID 8
#define SMMU 0x09050000UL
#define GIC 0x08000000UL
#define UART 0x09000000UL
#define SPI 36
#define IRQ_BIT (1u<<(SPI-32))
#define RAM 0x40080000UL
#define XN (3UL<<53)
#define USER (1UL<<6)
#define RO (1UL<<7)
#define NORMAL 0x703UL
#define DEVICE 0x707UL
#define MARK 0xa5a5a5a55a5a5a5aUL
extern u64 cpu_tables[5][512], streams[512], dma_tables[1536];
extern volatile u64 events[512], sentinel[512];
extern void build_dma(u64 *);
extern u64 bind_grant(u64 state,u64 device,u64 pool_slot,u64 irq,u64 epoch);
extern u64 irq_grant(u64 state,u64 slot,u64 epoch);
extern u64 release_grant(u64 state,u64 device,u64 epoch);
extern u64 ip_tables[5][512], commands[512];
extern u8 ip_top[];
extern void ip_actor(u64);
extern u64 allow_loan(u64,u64,u64,u64,u64,u64,u64);
extern u64 dma_leaf(u64);
struct context { u64 x[31], pc, sp, psr; };
static struct context saved[2];
static u64 actor, busy, epoch, page, syncs, handoffs, blocked, ip_probes, rejected;
static unsigned producer;
static u64 state, irqs, denied, probes, notified;

static void out(char c) {
    while (REG32(UART+24)&32) {}
    wr32(UART,c);
}
static void logword(char tag,u64 x) {
    out(tag);
    for (int i=60;i>=0;i-=4) {
        unsigned d=(x>>i)&15;
        out(d<10?'0'+d:'a'+d-10);
    }
    out('\n');
}
static _Noreturn void stop(u64 error) {
    logword(error?'E':'Z',error);
    barrier();
    __asm__ volatile("mov x0, #8\nmovk x0,#0x8400,lsl #16\nhvc #0" ::: "x0","memory");
    for (;;) {}
}
static void check(int condition, u64 code) { if (!condition) stop(code); }

static void pci_prepare(void) {
    check(REG32(PCI)==0x10411af4,1);
    wr16(PCI+4,0);               // bus mastering off while binding
    // Require the modern QEMU BAR4 layout, four separate 4 KiB windows.
    unsigned caps=0, ptr=REG8(PCI+0x34);
    for (int i=0;ptr && i<32;i++) {
        check(ptr>=0x40 && !(ptr&3),2);
        u64 p=PCI+ptr;
        if (REG8(p)==9) {
            unsigned kind=REG8(p+3);
            if (kind>=1 && kind<=4) {
                unsigned page=kind==1?0:kind==2?3:kind==3?1:2;
                check(REG8(p+4)==4 && REG32(p+8)==4096*page,0x100+kind);
                if (kind==2) check(REG32(p+16)==4,3);
                caps|=1u<<kind;
            }
        }
        ptr=REG8(p+1);
    }
    check(caps==30,4);
    wr32(PCI+0x20,BAR);
    wr32(PCI+0x24,0);
    wr16(PCI+4,2);
    // Platform provisioning check while bus mastering is still disabled.
    // Do not hand out an endpoint which cannot use translated addresses.
    wr32(BAR,1);
    check(REG32(BAR+4)&2,8);
    wr32(BAR,0);
}

static void protect_dma(void) {
    logword('H',REG32(SMMU));
    check((REG32(SMMU)&1) && !REG32(SMMU+0x24),5);
    for (unsigned i=0;i<512;i++) {
        streams[i]=0;
        events[i]=0;
        sentinel[i]=MARK;
    }
    build_dma(dma_tables);
    // Linear table, 64 streams. Only PCI RID 8 has a valid STE.
    // Stage 2, AArch64 4 KiB granule, level 1 start, 39 input bits,
    // 40 output bits, WBWA inner-shareable walks, VMID 1, record faults.
    u64 *ste=&streams[8*8];
    ste[2]=1 | (0x23559UL<<32) | (1UL<<51) | (1UL<<58);
    ste[3]=(u64)dma_tables;
    ste[0]=1 | (6<<1);
    barrier();
    wr32(SMMU+0x44,(1u<<31)|(1u<<20)); // GBPA.UPDATE | ABORT
    wr64(SMMU+0x80,(u64)streams);
    wr32(SMMU+0x88,6);
    wr64(SMMU+0xa0,(u64)events | 5);
    wr64(SMMU+0x90,(u64)commands | 5);
    wr32(SMMU+0x20,13);             // SMMUEN | EVENTQEN | CMDQEN
    barrier();
    check(REG32(SMMU+0x24)==13,6);
}

void prepare(void) {
    logword('K',1);
    pci_prepare();
    protect_dma();
    // INTx level interrupt to affinity 0, initially disabled.
    wr32(GIC+0x84,REG32(GIC+0x84)|IRQ_BIT);
    wr8(GIC+0x400+SPI,0x80);
    wr64(GIC+0x6000+SPI*8,0);
    epoch=1;
    saved[1].pc=(u64)ip_actor;
    saved[1].sp=(u64)ip_top;
    saved[1].psr=0x340;
    for (int who=0;who<2;who++) {
    u64 (*t)[512]=who ? ip_tables : cpu_tables;
    for (int i=0;i<5;i++)
        for (int j=0;j<512;j++) t[i][j]=0;
    t[0][0]=(u64)t[1]|3;
    t[0][1]=(u64)t[2]|3;
    t[2][0]=(u64)t[3]|3;
    t[1][BAR>>21]=(u64)t[4]|3;
    for (unsigned i=0;i<512;i++)
        if (i==GIC>>21 || i==UART>>21 || i==PCI>>21)
            t[1][i]=(i*0x200000UL) | XN | 0x705;
    for (unsigned i=0;i<45;i++) {
        u64 flags;
        if (i<4) flags=RO | (1UL<<54);
        else if (i<18 || i>=39) flags=XN;
        else if ((!who && i>=20 && i<24) || (who && i>=34 && i<38))
            flags=USER | RO | (1UL<<53);
        else if ((!who && (i==24 || i==25)) || (who && i==38))
            flags=USER | XN;
        else continue;
        t[3][128+i]=(RAM+i*4096) | NORMAL | flags;
    }
    }
    barrier();
}

static void maps(int on) {
    for (unsigned i=0;i<4;i++)
        cpu_tables[4][i]=on ? (BAR+i*4096)|DEVICE|USER|XN : 0;
    for (unsigned i=0;i<8;i++)
        cpu_tables[3][128+26+i]=on ? (u64)&pool[i*4096]|NORMAL|USER|XN : 0;
    __asm__ volatile("dsb ishst\ntlbi vmalle1\ndsb ish\nisb" ::: "memory");
}

// Single CPU. No return to user mode in either mapping gap. Flush
// global translations too, since both roots use the same ASID.
static void flush_cpu(void) {
    asm volatile("dsb ishst\ntlbi vmalle1\ndsb ish\nisb" ::: "memory");
}

static void dispatch(u64 *r,u64 value) {
    struct context *old=&saved[actor];
    for (int i=0;i<31;i++) old->x[i]=r[i];
    asm volatile("mrs %0,elr_el1\nmrs %1,sp_el0\nmrs %2,spsr_el1"
                 :"=r"(old->pc),"=r"(old->sp),"=r"(old->psr));
    actor^=1;
    struct context *next=&saved[actor];
    u64 root=actor ? (u64)ip_tables : (u64)cpu_tables;
    asm volatile("dsb sy\nmsr ttbr0_el1,%0\nisb"::"r"(root):"memory");
    flush_cpu();
    asm volatile("msr elr_el1,%0\nmsr sp_el0,%1\nmsr spsr_el1,%2"
                 ::"r"(next->pc),"r"(next->sp),"r"(next->psr):"memory");
    for (int i=1;i<31;i++) r[i]=next->x[i];
    r[0]=value;
    handoffs++;
}

// Coherent QEMU, VMID 1, no ATS. Serialize each pair of commands. No
// ownership change on timeout, error or an incomplete invalidation.
static void set_dma(u64 descriptor) {
    dma_tables[1024+2+page]=descriptor;
    unsigned i=2*(producer&31);
    commands[i]=0x28 | (1UL<<32);   // TLBI_S12_VMALL
    commands[i+1]=0;
    commands[i+2]=0x46;             // CMD_SYNC
    commands[i+3]=0;
    barrier();
    producer=(producer+2)&63;
    wr32(SMMU+0x98,producer);
    barrier();
    for (unsigned n=0;n<100000;n++) {
        check(REG32(SMMU+0x60)==REG32(SMMU+0x64),0x601);
        if (REG32(SMMU+0x9c)==producer) {
            barrier();
            syncs++;
            return;
        }
    }
    stop(0x602);
}

static void transfer_page(int to_stack) {
    u64 *driver=&cpu_tables[3][128+26+2+page];
    u64 *ip=&ip_tables[3][(SLOT>>12)&511];
    u64 leaf=dma_leaf(2+page);
    u64 mapping=(leaf & ~4095UL) | NORMAL | USER | XN;
    if (to_stack) {
        check(*driver==mapping && !*ip && dma_tables[1026+page]==leaf,0x603);
        *driver=0;
        flush_cpu();
        set_dma(0);
        *ip=mapping;
    } else {
        check(!*driver && *ip==mapping && !dma_tables[1026+page],0x604);
        *ip=0;
        flush_cpu();
        set_dma(leaf);
        *driver=mapping;
    }
    busy=to_stack;
}

void interrupt(void) {
    u64 id;
    __asm__ volatile("mrs %0,icc_iar1_el1":"=r"(id));
    if (id==1023) return;
    check(id==SPI && state==1,0x200+id);
    wr32(GIC+0x184,IRQ_BIT);
    barrier();
    ++irqs;
    __asm__ volatile("msr icc_eoir1_el1,%0\nisb" :: "r"(id) : "memory");
}
static int intact(void) {
    barrier();
    for (unsigned i=0;i<512;i++) if (sentinel[i]!=MARK) return 0;
    return 1;
}
void trap(u64 esr,u64 far,u64 *r) {
    if ((esr>>26)==0x24) {
        // Only skip the expected read probes in the test program.
        u64 pc;
        __asm__ volatile("mrs %0, elr_el1":"=r"(pc));
        static const u64 expected[]={BAR,(u64)pool,PROTECTED,BAR,(u64)pool};
        if (actor) {
            check(busy && !(esr&64) && ip_probes<2 && far==expected[ip_probes],0x301);
            ip_probes++;
        } else if (busy) {
            check((esr&64) && (esr&63)==7 && !blocked &&
                  far==(u64)pool+(2+page)*STRIDE+HEADER+42,0x302);
            blocked++;
        } else {
            check(probes<5 && !(esr&64) && far==expected[probes] &&
                  state==(probes<2 ? 0 : probes==2 ? 1 : 2),0x300);
            probes++;
        }
        __asm__ volatile("msr elr_el1,%0" :: "r"(pc+4));
        return;
    }
    if (esr!=0x56000000) { logword('F',far); stop(esr); }
    u64 a=r[0],b=r[1],c=r[2],d=r[3];
    u64 op=r[8];
    if (op==OFFER || op==DONE) {
        int send=op==OFFER;
        u64 index=send ? a : page;
        if (state!=1 || !allow_loan(send ? 1 : 2,actor,busy,epoch,
                                    send ? c : a,index,b)) {
            rejected++;
            r[0]=~0UL;
            return;
        }
        page=index;
        transfer_page(send);
        if (!send) epoch++;
        dispatch(r,send ? (epoch<<16)|b : b);
        return;
    }
    if (op==PAUSE_TEST || op==RESUME_TEST) {
        if (!busy || a!=epoch || actor!=(op==PAUSE_TEST)) {
            rejected++;
            r[0]=~0UL;
            return;
        }
        dispatch(r,actor ? PAUSED : 1);
        return;
    }
    if (actor || (busy && op!=LOG && op!=FAULT)) {
        if (!op) stop(0x500+a);
        rejected++;
        r[0]=~0UL;
        return;
    }
    r[0]=0;
    switch (op) {
    case BIND:
        if (!bind_grant(state,a,b,c,d)) { denied++; break; }
        maps(1);
        state=1;
        wr16(PCI+4,6);
        wr32(GIC+0x104,IRQ_BIT);
        barrier();
        r[0]=1;
        break;
    case NOTIFY:
        if (!irq_grant(state,a,b)) { denied++; break; }
        // Read until an interrupt has been delivered, then use c=1
        // to rearm after EL0 has acknowledged the PCI ISR register.
        r[0]=irqs;
        if (c && irqs!=notified) {
            notified=irqs;
            wr32(GIC+0x104,IRQ_BIT);
            barrier();
        }
        break;
    case REVOKE:
        if (!release_grant(state,a,b)) { denied++; break; }
        wr32(GIC+0x184,IRQ_BIT);
        wr16(PCI+4,0);
        barrier();
        check(!(REG16(PCI+4)&6),7);
        maps(0);
        state=2;
        r[0]=1;
        break;
    case LOG: logword('U',a); break;
    case FAULT:
        barrier();
        r[0]=events[0];
        break;
    case FINISH:
        logword('I',irqs);
        logword('D',denied);
        logword('P',probes);
        logword('S',events[0]);
        logword('W',events[1]);
        logword('A',events[2]);
        logword('G',intact());
        check(state==2 && probes==5 && denied==8 && intact(),0x400);
        logword('L',epoch-1);
        logword('C',handoffs);
        logword('T',syncs);
        logword('B',blocked);
        logword('R',rejected);
        if (a!=1) check(irqs && notified && ip_probes==2 && syncs==2*(epoch-1),0x403);
        if (a) check((events[0]&255)==0x10 && (events[0]>>32)==8 &&
                     (events[1]&((1UL<<39)|(1UL<<35)))==(1UL<<39) &&
                     events[2]==(a==1 ? PROTECTED : IOVA+2*STRIDE),0x401);
        else check(!events[0] && irqs && notified,0x402);
        stop(0);
    default: stop(0x500+a);
    }
}
