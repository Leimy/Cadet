// QEMU virt, built once before the MMU is enabled.
#include "layout.h"
#include "ipc.h"
typedef unsigned long word;
extern word tables[],report[];
enum { PAGE=4096, L3=1024, PAGES=512 };
#define XN (1UL<<54)
#define PXN (1UL<<53)
#define RO (1UL<<7)
#define USER (0x703UL | 1UL<<6 | 1UL<<11 | PXN)
#define PRIV (0x703UL | PXN | XN)

static void map(word *root,word va,word pa,word length,word flags) {
    for (word off=0;off<length;off+=PAGE)
        root[L3+((va+off)/PAGE)%PAGES]=(pa+off)|flags;
}

// Keep common kernel mappings, with no inherited user stack or code.
static void init_root(word *root,word base) {
    for (word i=0;i<3*PAGES;i++) root[i]=0;
    root[0]=tables[0];
    root[1]=(word)(root+PAGES)|3;
    root[PAGES]=(word)(root+2*PAGES)|3;
    for (word i=0;i<=29;i++) {
        word slot=L3+(base/PAGE)%PAGES+i;
        if (i!=3 && (i<9 || i>13)) root[slot]=tables[slot];
    }
}
#ifdef STORAGE
// The standalone recovery fixture still uses a single executable.
void map_policy(word *actor,word base) {
    word *loader=tables+4*3*PAGES;
    init_root(actor,base);
    map(tables,FILE_BASE,FILE_BASE,FILE_LIMIT,(USER & ~(1UL<<6))|XN);
    map(loader,FILE_BASE,FILE_BASE,FILE_LIMIT,USER|XN|RO);
    map(loader,CODE_BASE,CODE_BASE,WINDOW,USER|XN);
    map(loader,DATA_BASE,DATA_BASE,WINDOW,USER|XN);
    map(loader,STACK_BASE,STACK_BASE,STACK_SIZE,USER|XN);
    map(actor,CODE_BASE,CODE_BASE,WINDOW,USER|RO);
    map(actor,DATA_BASE,DATA_BASE,WINDOW,USER|XN);
    map(actor,STACK_BASE,STACK_BASE,STACK_SIZE,USER|XN);
    report[1]=1;
}
#else
_Static_assert(FIRST_STACK+CONTEXTS*PAGE<=BANK_ROOT(0) && BANK_ROOT(BANKS)<=0x40200000UL &&
               ACTOR_ID(CONTEXTS-1)<BANK_ASID(0),"native root pool overlap");
static void pool(word *root) {
    map(root,0x40140000,0x40140000,5*PAGE,PRIV);
#ifdef KEEL_NOTIFICATIONS
    // The same privileged, non-executable block in every address space.
    root[PAGES+((SMP_BASE>>21)%PAGES)]=SMP_BASE|(PRIV & ~2UL);
#endif
}
void map_policy(word *first,word base) {
    word *policy=tables+3*PAGES;
    pool(tables);
    pool(policy);
    map(tables,SERIAL_PAGE,0x09000000,PAGE,USER|XN|(1UL<<2));
    map(tables,FILE_BASE,FILE_BASE,FILE_LIMIT,USER|XN);
    // A second EL0 text page shared only by the two resident services.
    map(tables,CODE_BASE,CODE_BASE,PAGE,USER|RO);
    map(policy,CODE_BASE,CODE_BASE,PAGE,USER|RO);
#ifdef KEEL_NOTIFICATIONS
    _Static_assert(EL1_STACKS+MAX_CPUS*PAGE<=DISPATCH_PA &&
                   DISPATCH_PA+MAX_CPUS*PAGE<=SMP_END &&
                   SCHED_STACKS+MAX_CPUS*PAGE<=0x40200000,"CPU stack overlap");
    map(policy,SCHED_STACKS,DISPATCH_PA,MAX_CPUS*PAGE,USER|XN);
#else
    map(policy,SCHED_STACKS,SCHED_STACKS,CPU_SLOTS*PAGE,USER|XN);
#endif
    map(policy,POLICY_PAGE,POLICY_PAGE,6*PAGE,USER|XN);
    map(tables,POLICY_PAGE,POLICY_PAGE,6*PAGE,USER|XN);
    const word code=L3+(base/PAGE)%PAGES+3;
    for (word i=0;i<CONTEXTS;i++) {
        word id=ACTOR_ID(i);
        word *actor=id==6 ? first : id==4 ? tables+9*PAGES : (word *)EXTRA_ROOT(id);
        word *loader=id<=6 ? tables+(id-2)*3*PAGES : (word *)EXTRA_ROOT(id-1);
        init_root(actor,base);
        init_root(loader,base);
        pool(actor);
        pool(loader);
        loader[code]=tables[code];
        map(loader,LOADER_STACK,FIRST_STACK+i*PAGE,PAGE,USER|XN);
        map(loader,FILE_BASE,FILE_BASE,FILE_LIMIT,USER|XN|RO);
        word pa=FIRST_IMAGE+i*(WINDOW*2+STACK_SIZE);
        map(loader,CODE_BASE,pa,WINDOW,USER|XN);
        map(loader,DATA_BASE,pa+WINDOW,WINDOW,USER|XN);
        map(loader,STACK_BASE,pa+2*WINDOW,STACK_SIZE,USER|XN);
        map(actor,CODE_BASE,pa,WINDOW,USER|RO);
        map(actor,DATA_BASE,pa+WINDOW,WINDOW,USER|XN);
        map(actor,STACK_BASE,pa+2*WINDOW,STACK_SIZE,USER|XN);

        if (i<BANKS) {
            word *bank=(word *)BANK_ROOT(i);
            init_root(bank,base);
            pool(bank);
            map(bank,CODE_BASE,pa,WINDOW,USER|RO);
            map(bank,DATA_BASE,BANK_PA(i),WINDOW,USER|XN);
            map(bank,STACK_BASE,BANK_PA(i)+WINDOW,STACK_SIZE,USER|XN);
            map(loader,BANK_ALIAS,BANK_PA(i),WINDOW+STACK_SIZE,USER|XN);
        }

        // Check both roots, including every non-image leaf. The only
        // shared executable pages are the immutable instructions.
        for (word j=0;j<PAGES;j++) {
            word va=0x40000000UL+j*PAGE;
            word leaf=actor[L3+j],expected=0;
            if (va>=CODE_BASE && va<CODE_BASE+WINDOW) expected=pa+va-CODE_BASE;
            if (va>=DATA_BASE && va<DATA_BASE+WINDOW) expected=pa+WINDOW+va-DATA_BASE;
            if (va>=STACK_BASE && va<STACK_BASE+STACK_SIZE) expected=pa+2*WINDOW+va-STACK_BASE;
            if (expected) {
                if (leaf!=(expected|USER|(va<DATA_BASE ? RO : XN)) ||
                    loader[L3+j]!=(expected|USER|XN)) return;
            } else if ((leaf&0x43)==0x43) return;
            if (i<BANKS) {
                word other=((word *)BANK_ROOT(i))[L3+j];
                if (expected && va>=DATA_BASE) {
                    word off=expected-pa-WINDOW;
                    word alias=L3+((BANK_ALIAS+off)/PAGE)%PAGES;
                    if (other!=((BANK_PA(i)+off)|USER|XN) || loader[alias]!=other) return;
                } else if (other!=leaf) return;
            }
        }
    }
    report[1]=1;
}
#endif
