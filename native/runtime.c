#include "actor.h"
#include "port.h"
#include "../kernel/ipc.h"

void cadet_yield(unsigned long reply) {
    invoke(K_YIELD,reply,0);
}
void cadet_propose(Handle delegation) {
    invoke(K_BEGIN,delegation,0);
}
_Noreturn void cadet_redirect(Handle delegation) {
    invoke(K_COMMIT,delegation,0);
    __builtin_trap();
}

long cadet_get(Handle work, unsigned key) {
    return (long)invoke(K_READ,work,key);
}
_Noreturn void cadet_reply(long value) {
    invoke(K_REPLY,value,0);
    __builtin_trap();
}
