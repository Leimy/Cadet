#include "test.h"

// In this domain, 2 and 3 are urgent. The unrelated job outranks 1
// whenever the compiler has no urgent waiters.
static word choose(snapshot s, int other_ready) {
    word ready = s.dependencies & 7;
    word holder = s.dependencies >> 3;
    if (ready & 6)
        return holder ? holder : ((ready & 2) ? 2 : 3);
    if (other_ready) return 4;
    return ready & 1;
}

void scheduler(void) {
    word mode = scenario();
    configure(mode);
    snapshot s;
    do { s = observe(); } while (s.dependencies != 1);
    if (dispatch(1, s.version, 1) != PREEMPTED) fail();

    // The build yielded. Wait for both offers before letting it inherit.
    do { s = observe(); } while ((s.dependencies & 7) != 7);
    int other_ready = 1;
    int inject = mode == DURING;
    for (;;) {
        s = observe();
        word job = choose(s, other_ready);
        if (!job) finish();
        if (inject && (s.dependencies & 7) == 5) {
            // Intentionally keep our earlier choice and version while
            // the remaining urgent waiter withdraws on CPU 3.
            if (job != 1) fail();
            while (!release_waiter()) {}
            inject = 0;
        }
        word result = dispatch(job, s.version, 1);
        if (result == RETRY || result == PREEMPTED) continue;
        if (result != FINISHED) fail();
        if (job == 4) other_ready = 0;
    }
}
