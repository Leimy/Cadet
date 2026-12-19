#include "test.h"
#include "service.h"

// Dedicated four-CPU probes. The benchmark stays in supervisor.c.
enum { HEALTHY, SPIN, POLL, CASCADE, BOTH, LATE };

static _Noreturn void spin(void) {
    for (;;) __asm__ volatile("");
}

void scheduler(void) {
    word mode = scenario();
    configure(DURING);
    if (request(INIT,2,0) == UNAVAILABLE) fail();  // Fennel
    snapshot s;
    do { s=observe(); } while (s.dependencies != 1);
    if (dispatch(1,s.version,1) != PREEMPTED) fail();
    do { s=observe(); } while ((s.dependencies & 7) != 7);

    word other=1, inject=1;
    for (;;) {
        s=observe();
        if (s.dependencies == 9 && other) {
            if (mode == POLL) for (;;) (void)observe();
            if (mode == SPIN || mode == BOTH) spin();
            if (mode == CASCADE) {
                if (request(STALL,s.dependencies,other) != UNAVAILABLE) fail();
                spin();
            }
        }
        word job=request(DECIDE,s.dependencies,other);
        if (!job) record(mode,0,0,0,0,0,0,0);
        if (job > 4) fail();
        if (inject && (s.dependencies & 7) == 5) {
            if (job != 1) fail();
            while (!release_waiter()) {}
            inject=0;
        }
        word result=dispatch(job,s.version,1);
        if (result == RETRY || result == PREEMPTED) continue;
        if (result != FINISHED) fail();
        if (job == 4) {
            other=0;
            if (mode == LATE) spin();
        }
    }
}

// A fresh stack and address space. Reconstruct the decision from public
// facts, with no pointer into the previous supervisor or the Fennel VM.
void successor(word receipt) {
    word mode=scenario();
    if (mode == BOTH) spin();
    word other=!receipt, jobs=0;
    snapshot first=observe(), s=first;
    for (;;) {
        word job=choose_c(s.dependencies,other,0);
        if (!job) record(mode,1,first.version,first.dependencies,receipt,jobs,0,0);
        word result=dispatch(job,s.version,1);
        if (result == FINISHED) {
            jobs++;
            if (job == 4) other=0;
        } else if (result != RETRY && result != PREEMPTED) fail();
        s=observe();
    }
}
