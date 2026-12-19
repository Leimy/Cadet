// Additional fixed mappings for the native image only, built before MMU enable.
// ASID 5 runs the loader. ASID 6 runs the clerk. Only CPU 0 uses either.
#include "layout.h"
typedef unsigned long word;
extern word tables[];
enum { PAGE=4096, L3=1024, PAGES=512 };
#define XN (1UL<<54)
#define PXN (1UL<<53)
#define RO (1UL<<7)
#define USER (0x703UL | 1UL<<6 | 1UL<<11 | PXN)

static void map(word *root,word start,word length,word flags) {
    for (word a=start;a<start+length;a+=PAGE)
        root[L3+(a/PAGE)%PAGES]=a|flags;
}

void map_policy(word *actor,word base) {
    word *loader=tables+4*3*PAGES;
    // Copy only common privileged mappings. No scheduler text or client stack.
    for (int i=0;i<3*PAGES;i++) actor[i]=0;
    actor[0]=tables[0];
    actor[1]=(word)(actor+PAGES)|3;
    actor[PAGES]=(word)(actor+2*PAGES)|3;
    for (int i=0;i<=29;i++) {
        int slot=L3+(base/PAGE)%PAGES+i;
        if (i!=3 && (i<9 || i>13)) actor[slot]=tables[slot];
    }
    // CPU 1 receives bytes at EL1. The loader can only read that buffer.
    map(tables,FILE_BASE,FILE_LIMIT,(USER & ~(1UL<<6))|XN);
    map(loader,FILE_BASE,FILE_LIMIT,USER|XN|RO);
    map(loader,CODE_BASE,WINDOW,USER|XN);
    map(loader,DATA_BASE,WINDOW,USER|XN);
    map(loader,STACK_BASE,STACK_SIZE,USER|XN);
    map(actor,CODE_BASE,WINDOW,USER|RO);
    map(actor,DATA_BASE,WINDOW,USER|XN);
    map(actor,STACK_BASE,STACK_SIZE,USER|XN);
}
