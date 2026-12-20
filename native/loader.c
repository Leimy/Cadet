// The scheduler doubles as the EL0 loader. It never executes the bytes it copies.
#include <elf.h>
#include "layout.h"
#include "port.h"

static const unsigned char *const file=(const unsigned char *)FILE_BASE;

static const Elf64_Phdr *segment(const Elf64_Phdr *p,word base,word size,unsigned flags) {
    if (p->p_type!=PT_LOAD || p->p_flags!=flags || p->p_vaddr!=base ||
        p->p_align!=4096 || p->p_offset%4096 || p->p_offset>size ||
        p->p_filesz>size-p->p_offset || p->p_filesz>p->p_memsz ||
        p->p_memsz>WINDOW) return 0;
    return p;
}

static void fill(const Elf64_Phdr *p,word destaddr) {
    unsigned char *dest=(unsigned char *)destaddr;
    for (word i=0;i<WINDOW;i++)
        dest[i]=i<p->p_filesz ? file[p->p_offset+i] : 0;
}

static word load(word size) {
    word router=size&ROUTER_LOAD;
    size&=~ROUTER_LOAD;
    const Elf64_Ehdr *h=(const Elf64_Ehdr *)file;
    const unsigned char *id=h->e_ident;
    if (size<sizeof *h || size>FILE_LIMIT ||
        id[EI_MAG0]!=ELFMAG0 || id[EI_MAG1]!=ELFMAG1 ||
        id[EI_MAG2]!=ELFMAG2 || id[EI_MAG3]!=ELFMAG3 ||
        id[EI_CLASS]!=ELFCLASS64 || id[EI_DATA]!=ELFDATA2LSB ||
        id[EI_VERSION]!=EV_CURRENT || h->e_version!=EV_CURRENT ||
        h->e_type!=ET_EXEC || h->e_machine!=EM_AARCH64 ||
        h->e_ehsize!=sizeof *h || h->e_phentsize!=sizeof(Elf64_Phdr) ||
        h->e_phnum!=2 || h->e_phoff!=sizeof *h ||
        size-sizeof *h<2*sizeof(Elf64_Phdr)) return 0;
    const Elf64_Phdr *ph=(const Elf64_Phdr *)(file+h->e_phoff);
    const Elf64_Phdr *rx=segment(ph,CODE_BASE,size,PF_R|PF_X);
    const Elf64_Phdr *rw=segment(ph+1,DATA_BASE,size,PF_R|PF_W);
    if (!rx || !rw || !rx->p_offset || rx->p_offset+rx->p_filesz>rw->p_offset ||
        h->e_entry%4 || h->e_entry<CODE_BASE || h->e_entry>CODE_BASE+rx->p_filesz-4)
        return 0;
    fill(rx,router ? ROUTER_CODE : CODE_BASE);
    fill(rw,router ? ROUTER_DATA : DATA_BASE);
    unsigned char *stack=(unsigned char *)(router ? ROUTER_STACK : STACK_BASE);
    for (word i=0;i<STACK_SIZE;i++) stack[i]=0;
    return h->e_entry;
}

void scheduler(void) {
    for (;;) {
        word size=invoke(STEP,0,0);
        if (size) invoke(READY,load(size),0);
    }
}
#ifdef STORAGE
#include "../storage/client.inc"
#else
void client(word cpu) {
    word op=cpu==1 ? POST : cpu==2 ? OFFER : OBSERVE;
    for (;;) invoke(op,0,0);
}
#endif
