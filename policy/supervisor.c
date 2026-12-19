#include "test.h"
#include "service.h"

// Trusted supervisor retains dispatch and the observed revision. The
// policy actor receives only the dependency bits and the competing job.
void scheduler(void) {
    word mode = scenario(), lang = mode % 3;
    configure(DURING);
    word t = ticks();
    word arena = request(INIT,lang,0);
    word init = ticks()-t;
    if (arena == UNAVAILABLE || (!!lang != !!arena)) fail();
    word sum = 0;
    t = ticks();
    for (word i=0; i<LOCAL_N; i++) sum += choose_c(input(i),i&1,0);
    word direct = ticks()-t;
    if (request(BATCH,0,0) != sum) fail();
    word total = 0;
    t = ticks();
    for (word i=0; i<IPC_N; i++) total += request(SAMPLE,input(i),i&1);
    word ipc = ticks()-t;
    if (total*(LOCAL_N/IPC_N) != sum) fail();
    for (word i=0; i<64; i++)
        if (request(SAMPLE,input(i),i&1) != choose_c(input(i),i&1,0)) fail();

    snapshot s;
    do { s=observe(); } while (s.dependencies != 1);
    if (dispatch(1,s.version,1) != PREEMPTED) fail();
    do { s=observe(); } while ((s.dependencies & 7) != 7);

    word other=1, inject=1, fallback=0;
    for (;;) {
        s=observe();
        word job = UNAVAILABLE;
        if (!fallback) {
            word hang = mode >= 3 && s.dependencies == 9 && other;
            job = request(hang ? STALL : DECIDE,s.dependencies,other);
            // Reject impossible replies before exercising dispatch authority.
            word owner = s.dependencies >> 3;
            if (job > 4 || (job == 0 && (s.dependencies || other)) ||
                (job == 4 && !other) ||
                (job >= 1 && job <= 3 && ((owner && owner != job) ||
                  !(s.dependencies & (1UL << (job-1)))))) {
                // Retire this binding for the rest of the run. Re-observe
                // after the timeout since dependencies may have changed.
                fallback=1;
                continue;
            }
        } else job = choose_c(s.dependencies,other,0);
        if (!job) record(direct,ipc,LOCAL_N,init,arena,fallback,sum,mode);
        if (inject && (s.dependencies & 7) == 5) {
            if (job != 1) fail();
            while (!release_waiter()) {}
            inject=0;
        }
        word result=dispatch(job,s.version,1);
        if (result == RETRY || result == PREEMPTED) continue;
        if (result != FINISHED) fail();
        if (job == 4) other=0;
    }
}
