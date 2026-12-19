// CPU 1 reads the current result before requesting any executable.
#include "protocol.h"
static void storage_read(void) {
    word read[]={READ_TOTAL,report[0]}, row[3];
    send_words(read,2);
    receive(row,sizeof row);
    if (row[1]) {
        s.reply[0]=row[0];
        s.reply[2]=row[2];
        advance(SEND);
        return;
    }
    word load=LOAD_PROGRAM;
    send_words(&load,1);
    receive(&s.job,5*8);
    check(s.job.ticket==row[0] && s.job.size && s.job.size<=sizeof s.job.chunk);
    receive(s.job.chunk,s.job.size);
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
    word status=RECOVERED;
    if (s.epoch) {
        if (s.reply[1]) status=s.reply[1]==1 ? EXHAUSTED : FAULT;
        else {
            word put=PUT_TOTAL;
            send_words(&put,1);
            send_words(s.reply,6);
            receive(&status,sizeof status);
        }
    }
    word finish[]={DONE,s.reply[0],status,f->r[0],s.epoch,s.reply[4]}, ack;
    send_words(finish,6);
    receive(&ack,sizeof ack);
    check(ack==DONE);
    register word off asm("x0")=0x84000008;
    asm volatile("hvc #0"::"r"(off));
}
