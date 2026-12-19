// CPU 1 reads the current result before requesting any executable.
#include "protocol.h"
static void storage_read(void) {
#ifdef NATIVE
    word read[]={READ_AARCH64,report[0]}, row[3];
#else
    word read[]={READ_TOTAL,report[0]}, row[3];
#endif
    send_words(read,2);
    receive(row,sizeof row);
    if (row[1]) {
        s.reply[0]=row[0];
        s.reply[1]=row[1];
        s.reply[2]=row[2];
        advance(SEND);
        return;
    }
    word load=LOAD_PROGRAM;
    send_words(&load,1);
    receive(&s.job,5*8);
    check(s.job.ticket==row[0] && s.job.size);
#ifdef NATIVE
    check(s.job.size<=FILE_LIMIT);
    receive((void *)FILE_BASE,s.job.size);
#else
    check(s.job.size<=sizeof s.job.chunk);
    receive(s.job.chunk,s.job.size);
#endif
    advance(SPONSOR);
}

// The independent completion actor receives the value in EL0 and echoes
// it on ACK. A recovered result takes this path without entering the VM.
static void storage_finish(frame *f) {
    if (f->r[8]==OBSERVE) {
        f->r[0]=s.reply[2];
        f->r[1]=1;
        return;
    }
    check(f->r[8]==ACK && f->r[0]==s.reply[2]);
    word status=s.reply[1];
    // A rejected ELF was loaded but never started. Return the entire grant.
    word loaded=s.job.ticket!=0;
    if (loaded) {
        if (!s.epoch) {
            check(s.reply[1]==3 && !s.reply[4] && s.reply[5]==s.grant);
            s.reply[1]=2; // fault before the first actor tick
        }
        // Faults and exhausted attempts owe a receipt too.
        word put=PUT_TOTAL;
        send_words(&put,1);
        send_words(s.reply,6);
        receive(&status,sizeof status);
    }
    word finish[]={DONE,s.reply[0],status,f->r[0],loaded,s.reply[4]}, ack;
    send_words(finish,6);
    receive(&ack,sizeof ack);
    check(ack==DONE);
    register word off asm("x0")=0x84000008;
    asm volatile("hvc #0"::"r"(off));
}
