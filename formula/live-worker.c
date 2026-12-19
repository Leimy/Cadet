// Fresh arena for each trusted, host-compiled function. No host globals.
#include "live.h"
#include "vm.h"
LiveRequest inbox;
static word reads;

static int get(lua_State *L) {
    const char *key=lua_tostring(L,1);
    if (key && !strcmp(key,"units")) {
        reads|=1;
        lua_pushinteger(L,inbox.units);
    } else if (key && !strcmp(key,"rate")) {
        reads|=2;
        lua_pushinteger(L,inbox.rate);
    } else return lua_error(L);
    return 1;
}
void worker(void) {
    used=reads=0;
    vm=lua_newstate(allocate,NULL);
    struct chunk code={inbox.chunk,inbox.chunk+inbox.size};
    if (vm && lua_load(vm,reader,&code,"=fork","b")==LUA_OK &&
        lua_pcall(vm,0,1,0)==LUA_OK && lua_isfunction(vm,1)) {
        lua_createtable(vm,0,1);
        lua_pushcfunction(vm,get);
        lua_setfield(vm,2,"get");
        if (lua_pcall(vm,1,1,0)==LUA_OK && lua_isinteger(vm,-1))
            invoke(RESULT,lua_tointeger(vm,-1),reads);
    }
    invoke(RESULT,0,4);
    __builtin_trap();
}
