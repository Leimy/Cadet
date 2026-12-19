#include "../policy/guard.c"

// A sponsor receives local selectors. Neither the target PC nor tick
// amount is supplied as unchecked user data.
extern word failure(void);
extern word recover(word control, word funding, word epoch);
extern _Noreturn void acknowledge(word won, word tests);

void sponsor(word id, word control, word funding) {
    word epoch;
    do { epoch = failure(); } while (!epoch);
    if (epoch != 2 || id < 2 || id > 3) fail();
    if (recover(11-control,funding,epoch)) fail(); // other namespace
    if (recover(control,15-funding,epoch)) fail();
    if (recover(control,funding,epoch-1)) fail();
    word won = recover(control,funding,epoch);
    if (recover(control,funding,epoch)) fail();   // same failure replayed
    acknowledge(won,4);
}

// Two independently authorized templates. Each starts with a fresh
// snapshot. The entry identity is sent back in the final report.
static void resume_build(word tag) {
    snapshot s=observe(), first=s;
    word other=1, jobs=0;
    for (;;) {
        word job=choose_c(s.dependencies,other,0);
        if (!job) record(tag,jobs,first.version,first.dependencies,0,0,0,0);
        word result=dispatch(job,s.version,1);
        if (result == RETRY || result == PREEMPTED) { s=observe(); continue; }
        if (result != FINISHED) fail();
        if (job == 4) other=0;
        jobs++;
        s=observe();
    }
}
void replacement_a(void) { resume_build(2); }
void replacement_b(void) { resume_build(3); }
