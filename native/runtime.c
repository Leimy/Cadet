#include "actor.h"
#include "port.h"

long cadet_get(Handle work, unsigned key) {
    return (long)invoke(READ_WORK,work,key);
}
_Noreturn void cadet_reply(long value) {
    invoke(RESULT,value,0);
    __builtin_trap();
}
