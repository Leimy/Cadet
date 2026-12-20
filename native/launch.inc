// CPU 0, still under the loader's root. Make the new instructions visible
// before switching back to the actor root, even for a hot replacement.
extern word tables[];
word native_root __attribute__((section(".data.port")));
static void prepare(word entry,word router) {
    check(entry>=CODE_BASE && entry<CODE_BASE+WINDOW && !(entry&3));
    word ctr;
    asm volatile("mrs %0,ctr_el0":"=r"(ctr));
    word line=4UL<<((ctr>>16)&15);
    word base=router ? ROUTER_CODE : CODE_BASE;
    for (word a=base;a<base+WINDOW;a+=line)
        asm volatile("dc cvau,%0"::"r"(a):"memory");
    asm volatile("dsb ish; ic iallu; dsb ish; isb":::"memory");

    native_root=router ? ((word)(tables+3*3*512)|(4UL<<48)) :
                         ((word)vm_tables|(6UL<<48));
    Startup *start=(Startup *)(router ? ROUTER_STACK : STACK_BASE);
    *start=(Startup){1,sizeof *start,s.job.ticket,s.grant,report[0],s.job.ticket};
    for (word i=0;i<31;i++) vm_frame.r[i]=0;
    vm_frame.r[0]=STACK_BASE;
    vm_frame.pc=entry;
    vm_frame.sp=STACK_BASE+STACK_SIZE;
    s.reads=0;
}
