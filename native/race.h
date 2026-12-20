// Only in race.img, for one clerk at a time. Keep the two proposals
// live until both EL0 dispatchers are about to issue the real K_RUN.
typedef struct { word arrived,at; } Barrier;
_Static_assert(sizeof(Control)+sizeof(Barrier)<=6*4096,"race barrier overflow");
static Barrier *const barrier=(Barrier *)(POLICY_PAGE+sizeof(Control));

static void rendezvous(word cpu,word src) {
    word limit=now()+state->hz/4;
    word both=(1UL<<src)|(1UL<<((src+1)%CORES));
    word bit=1UL<<cpu;
    if ((__atomic_fetch_or(&barrier->arrived,bit,__ATOMIC_ACQ_REL)|bit)==both)
        __atomic_store_n(&barrier->at,now()+state->hz/1000,__ATOMIC_RELEASE);
    for (;;) {
        word at=__atomic_load_n(&barrier->at,__ATOMIC_ACQUIRE);
        if (at && now()>=at) return;
        if (now()>=limit) __builtin_trap();
    }
}
