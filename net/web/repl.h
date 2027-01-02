// Freestanding Lua 5.4. No FILE streams, libc jump buffer or process seed.
#define l_randomizePivot() 0u
#define luai_makeseed(L) 1u
typedef unsigned long guest_context[13];
int guest_save(guest_context) __attribute__((returns_twice));
_Noreturn void guest_restore(guest_context);
#define luai_jmpbuf guest_context
#define LUAI_TRY(L,c,a) do { if (!guest_save((c)->b)) { a } } while (0)
#define LUAI_THROW(L,c) guest_restore((c)->b)
void console_write(const char *, unsigned long);
#define lua_writestring(s,l) console_write(s,l)
#define lua_writeline() console_write("\n",1)
#define lua_writestringerror(s,p) ((void)0)
