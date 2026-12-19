#include "actor.h"

_Noreturn void _start(const Startup *start) {
    if (start->abi!=1 || start->size!=sizeof *start) __builtin_trap();
    cadet_reply(actor(start));
}
