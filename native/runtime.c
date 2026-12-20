#include "actor.h"
#include "port.h"
#include "route.h"

void cadet_propose(Handle delegation) {
    invoke(PROPOSE_WORK,delegation,0);
}
_Noreturn void cadet_redirect(Handle delegation) {
    invoke(COMMIT_WORK,delegation,0);
    __builtin_trap();
}

long cadet_get(Handle work, unsigned key) {
    return (long)invoke(READ_WORK,work,key);
}
_Noreturn void cadet_reply(long value) {
    invoke(RESULT,value,0);
    __builtin_trap();
}
