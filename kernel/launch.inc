// The live loader sees only its own destination pages at the standard
// virtual addresses. The actor may start on a different CPU.
static void prepare(frame *actor,word entry,word ticket,word grant) {
    check(entry>=CODE_BASE && entry<CODE_BASE+WINDOW && !(entry&3));
    word ctr;
    asm volatile("mrs %0,ctr_el0":"=r"(ctr));
    word line=4UL<<((ctr>>16)&15);
    for (word a=CODE_BASE;a<CODE_BASE+WINDOW;a+=line)
        asm volatile("dc cvau,%0"::"r"(a):"memory");
    asm volatile("dsb ish; ic ialluis; dsb ish; isb":::"memory");

    word *start=(word *)STACK_BASE;
    start[0]=1;
    start[1]=6*sizeof(word);
    start[2]=ticket;
    start[3]=grant;
    start[4]=report[0];
    start[5]=ticket;
    for (word i=0;i<31;i++) actor->r[i]=0;
    actor->r[0]=STACK_BASE;
    actor->pc=entry;
    actor->sp=STACK_BASE+STACK_SIZE;
}
