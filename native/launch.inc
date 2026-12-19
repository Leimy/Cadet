// CPU 0, still under the loader's root. Make the new instructions visible
// before switching back to the actor root, even for a hot replacement.
static void prepare(word entry) {
    check(entry>=CODE_BASE && entry<CODE_BASE+WINDOW && !(entry&3));
    word ctr;
    asm volatile("mrs %0,ctr_el0":"=r"(ctr));
    word line=4UL<<((ctr>>16)&15);
    for (word a=CODE_BASE;a<CODE_BASE+WINDOW;a+=line)
        asm volatile("dc cvau,%0"::"r"(a):"memory");
    asm volatile("dsb ish; ic iallu; dsb ish; isb":::"memory");

    Startup *start=(Startup *)STACK_BASE;
    *start=(Startup){1,sizeof *start,s.job.ticket,s.grant,report[0],s.job.ticket};
    for (word i=0;i<31;i++) vm_frame.r[i]=0;
    vm_frame.r[0]=(word)start;
    vm_frame.pc=entry;
    vm_frame.sp=STACK_BASE+STACK_SIZE;
    s.reads=0;
}
