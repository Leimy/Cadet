// Additional fixed mappings for the native image only, built before MMU enable.
// CPU 0 switches among the loader (5), conditional actor (4) and ordinary actor (6).
#include "layout.h"
typedef unsigned long word;
extern word tables[],report[];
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
#ifdef STORAGE
    map(tables,FILE_BASE,FILE_LIMIT,(USER & ~(1UL<<6))|XN);
#else
    // Two trusted user endpoints share one device page. Device memory
    // uses MAIR[1]. The loader and both executable roots have no such leaf.
    word serial=L3+(SERIAL_PAGE/PAGE)%PAGES;
    tables[serial]=tables[6*PAGES+serial]=0x09000000UL|USER|XN|(1UL<<2);
    map(tables,FILE_BASE,FILE_LIMIT,USER|XN);
#endif
    map(loader,FILE_BASE,FILE_LIMIT,USER|XN|RO);
    map(loader,CODE_BASE,WINDOW,USER|XN);
    map(loader,DATA_BASE,WINDOW,USER|XN);
    map(loader,STACK_BASE,STACK_SIZE,USER|XN);
    map(actor,CODE_BASE,WINDOW,USER|RO);
    map(actor,DATA_BASE,WINDOW,USER|XN);
    map(actor,STACK_BASE,STACK_SIZE,USER|XN);

    // Domain 4 is unused by the three client CPUs. Keep its privileged
    // mappings and remove the client text and private stack.
    word *alternate=tables+3*3*PAGES;
    alternate[L3+(base/PAGE)%PAGES+3]=0;
    alternate[L3+(base/PAGE)%PAGES+12]=0;
    static const word ranges[][3]={{CODE_BASE,ALT_CODE,WINDOW},
                            {DATA_BASE,ALT_DATA,WINDOW},
                            {STACK_BASE,ALT_STACK,STACK_SIZE}};
    for (word i=0;i<3;i++) {
        word va=ranges[i][0],pa=ranges[i][1],size=ranges[i][2];
        map(loader,pa,size,USER|XN);
        for (word off=0;off<size;off+=PAGE)
            alternate[L3+((va+off)/PAGE)%PAGES]=(pa+off)|USER|(i ? XN : RO);
    }
    // Check the actual EL0 leaves in both roots, including their backing
    // addresses. Neither actor can reach the other actor's pages.
    for (word i=0;i<PAGES;i++) {
        word va=0x40000000UL+i*PAGE,pa=0;
        for (word k=0;k<3;k++)
            if (va>=ranges[k][0] && va-ranges[k][0]<ranges[k][2])
                pa=ranges[k][1]+va-ranges[k][0];
        word a=alternate[L3+i],b=actor[L3+i];
        if (((a&0x43)==0x43)!=(pa!=0) || ((b&0x43)==0x43)!=(pa!=0)) return;
        if (pa && (pa==va || ((a>>12)&0xffffff)!=pa/PAGE ||
                   ((b>>12)&0xffffff)!=va/PAGE)) return;
    }
    report[1]=1;
}
