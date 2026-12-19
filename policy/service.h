#include "cadet.h"

enum { INIT, BATCH, SAMPLE, DECIDE, STALL };
enum { LOCAL_N = 8192, IPC_N = 1024 };
#define UNAVAILABLE (~0UL)
word request(word operation, word deps, word other);
_Noreturn void record(word direct, word ipc, word inside, word init,
                      word arena, word fallbacks, word sum, word mode);

static inline word ticks(void) {
    word t;
    __asm__ volatile("isb\nmrs %0, cntvct_el0" : "=r"(t) :: "memory");
    return t;
}

// Same inputs for all three policies, including an idle and a contested case.
static inline word input(word i) { return (i >> 1) & 31; }

static __attribute__((noinline,unused)) word choose_c(word deps, word other, word stuck) {
    while (stuck) __asm__ volatile("");
    word ready = deps & 7, owner = deps >> 3;
    if (ready & 6) return owner ? owner : (ready & 2 ? 2 : 3);
    return other ? 4 : ready & 1;
}
