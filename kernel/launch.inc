// CPU 0, still under the loader's root. Make the new instructions visible
// before switching back to the actor root, even for a hot replacement.
extern word tables[];
word native_root __attribute__((section(".data.port")));
static void prepare(word entry,word alternate,word ticket,word grant) {
    check(entry>=CODE_BASE && entry<CODE_BASE+WINDOW && !(entry&3));
    word ctr;
    asm volatile("mrs %0,ctr_el0":"=r"(ctr));
    word line=4UL<<((ctr>>16)&15);
    word base=alternate ? ALT_CODE : CODE_BASE;
    for (word a=base;a<base+WINDOW;a+=line)
        asm volatile("dc cvau,%0"::"r"(a):"memory");
    asm volatile("dsb ish; ic iallu; dsb ish; isb":::"memory");

    native_root=alternate ? ((word)(tables+3*3*512)|(4UL<<48)) :
                         ((word)vm_tables|(6UL<<48));
    word *start=(word *)(alternate ? ALT_STACK : STACK_BASE);
    start[0]=1;
    start[1]=6*sizeof(word);
    start[2]=ticket;
    start[3]=grant;
    start[4]=report[0];
    start[5]=ticket;
    for (word i=0;i<31;i++) vm_frame.r[i]=0;
    vm_frame.r[0]=STACK_BASE;
    vm_frame.pc=entry;
    vm_frame.sp=STACK_BASE+STACK_SIZE;
}
