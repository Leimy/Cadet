// The guest runs one trusted, precompiled, integer-only chunk. No I/O,
// debug library, C exception unwinder or host process environment.
_Noreturn void policy_fault(unsigned code);
#define luai_makeseed(L) 1u
#define luai_jmpbuf int
#define LUAI_TRY(L,c,a) do { a } while (0)
#define LUAI_THROW(L,c) policy_fault(100+(c)->status)
