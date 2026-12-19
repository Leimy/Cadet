// The only actor with FP/SIMD enabled. No standard Lua libraries opened.
#include "service.h"
#include <stddef.h>
#include <string.h>
#include <lua.h>

extern const char lua_start[], lua_end[], fnl_start[], fnl_end[];
static _Alignas(16) unsigned char arena[65536];
static size_t used;
static lua_State *vm;

// Monotonic allocation for one boot. Old blocks live until domain teardown.
static void *allocate(void *ud, void *p, size_t old, size_t n) {
    (void)ud;
    if (n == 0) return NULL;
    if (p && n <= old) return p;
    if (n > sizeof arena - used) return NULL;
    void *q = arena + used;
    used += (n + 15) & ~(size_t)15;
    if (p) memcpy(q, p, old);
    return q;
}
struct chunk { const char *data, *end; };
static const char *reader(lua_State *L, void *arg, size_t *len) {
    (void)L;
    struct chunk *s = arg;
    const char *p = s->data;
    *len = (word)s->end - (word)p;
    s->data = s->end;
    return *len ? p : NULL;
}

static word init(word language) {
    if (!language) return 0;
    vm = lua_newstate(allocate, NULL);
    struct chunk code = language == 1 ? (struct chunk){lua_start,lua_end}
                                     : (struct chunk){fnl_start,fnl_end};
    if (!vm || lua_load(vm, reader, &code, "=policy", "b") != LUA_OK ||
        lua_pcall(vm, 0, 1, 0) != LUA_OK || !lua_isfunction(vm, 1))
        return UNAVAILABLE;
    return used;
}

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
