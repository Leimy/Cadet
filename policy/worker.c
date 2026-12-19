#include "vm.h"

static word choose(word deps, word other, word stuck) {
    if (!vm) return choose_c(deps,other,stuck);
    lua_pushvalue(vm,1);
    lua_pushinteger(vm,deps);
    lua_pushboolean(vm,other);
    lua_pushboolean(vm,stuck);
    if (lua_pcall(vm,3,1,0) != LUA_OK || !lua_isinteger(vm,-1))
        return UNAVAILABLE;
    word job = lua_tointeger(vm,-1);
    lua_pop(vm,1);
    return job;
}

struct message { word op, deps, other; };
void worker(word op, word deps, word other) {
    for (;;) {
        word result, extra = 0;
        if (op == INIT) result = init(deps);
        else if (op == BATCH) {
            result = 0;
            word start = ticks();
            for (word i=0; i<LOCAL_N; i++) result += choose(input(i),i&1,0);
            extra = ticks()-start;
        } else result = choose(deps,other,op == STALL);
        // Reply and wait. Keep the VM and its stack across dispatches.
        register word x0 asm("x0") = result, x1 asm("x1") = extra, x2 asm("x2") = used;
        register word x8 asm("x8") = 13;
        asm volatile("svc #0" : "+r"(x0), "+r"(x1), "+r"(x2) : "r"(x8) : "memory");
        op = x0; deps = x1; other = x2;
    }
}
