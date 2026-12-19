// One pinned Lua state. The exact Fennel function exported from a Space
// runs with a read-only view of a versioned pair of input records.
#include "vm.h"
#include "port.h"
#include "inputs.h"

static word rate=RATE, reads, calls, slow;
static int get(lua_State *L) {
    const char *k=lua_tostring(L,1);
    if (k && !strcmp(k,"units")) {
        reads|=1;
        lua_pushinteger(L,UNITS);
    } else if (k && !strcmp(k,"rate")) {
        reads|=2;
        if (slow) {
            // Test pressure only. Hold the rate lookup for 20 ms so the
            // 2 ms grant expires with a real Lua call on the stack.
            word hz;
            asm volatile("mrs %0,cntfrq_el0":"=r"(hz));
            word start=ticks();
            while (ticks()-start<hz/50) {}
            slow=0;
        }
        lua_pushinteger(L,rate);
    } else return lua_error(L);
    return 1;
}

static word compute(void) {
    ++calls;
    reads=0;
    lua_pushvalue(vm,1);
    lua_pushvalue(vm,2);
    if (lua_pcall(vm,1,1,0)!=LUA_OK || !lua_isinteger(vm,-1)) return UNAVAILABLE;
    word total=lua_tointeger(vm,-1);
    lua_pop(vm,1);
    return reads==3 ? total : UNAVAILABLE;
}

void worker(void) {
    if (init(2)==UNAVAILABLE) __builtin_trap();
    lua_createtable(vm,0,1);
    lua_pushcfunction(vm,get);
    lua_setfield(vm,2,"get");
    word initial=compute();
    rate=invoke(READY,initial,calls);
    slow=1;
    for (;;) {
        word answer=compute();
        rate=invoke(RESULT,answer,calls);
    }
}
