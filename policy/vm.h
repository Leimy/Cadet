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

static inline word init(word language) {
    if (!language) return 0;
    vm = lua_newstate(allocate, NULL);
    struct chunk code = language == 1 ? (struct chunk){lua_start,lua_end}
                                     : (struct chunk){fnl_start,fnl_end};
    if (!vm || lua_load(vm, reader, &code, "=policy", "b") != LUA_OK ||
        lua_pcall(vm, 0, 1, 0) != LUA_OK || !lua_isfunction(vm, 1))
        return UNAVAILABLE;
    return used;
}
