// Each EL0 loader has writable, non-executable aliases for one destination.
#include <elf.h>
#include "../kernel/layout.h"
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
    fill(rx,CODE_BASE);
    fill(rw,DATA_BASE);
    unsigned char *stack=(unsigned char *)STACK_BASE;
    for (word i=0;i<STACK_SIZE;i++) stack[i]=0;
    return h->e_entry;
}

#ifdef STORAGE
void scheduler(void) {
    for (;;) {
        word size=invoke(STEP,0,0);
        if (size) invoke(READY,load(size),0);
    }
}
#include "../storage/client.inc"
#else
#include "../kernel/ipc.h"
// Enter only with the source stopped. Both banks are private to this
// loader. The executable mapping is read-only and shared by the two roots.
void save_bank(void) {
    word *copy=(word *)BANK_ALIAS;
    for (word i=0;i<WINDOW/sizeof(word);i++) *copy++=((word *)DATA_BASE)[i];
    for (word i=0;i<STACK_SIZE/sizeof(word);i++) *copy++=((word *)STACK_BASE)[i];
    invoke(K_READY,1,0);
    __builtin_trap();
}
void load_actor(word size) {
    invoke(K_READY,load(size),0);
    __builtin_trap();
}
#endif
