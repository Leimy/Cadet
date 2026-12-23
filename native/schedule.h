// Shared by the trusted EL0 dispatch loop and transport only.
#pragma once
#include "route.h"
#include "../kernel/layout.h"
#include "../kernel/ipc.h"
typedef struct {
    word turn,first,quantum,count,conditional,fixed;
    word gate,readers,generation,queued_at,delay,grace;
    Loss loss;
    Slice log[MAX_SLICES];
} Plan;
// A dispatcher and the transport synchronize only over the selected pair.
typedef struct __attribute__((aligned(64))) {
    word lock,enabled,current,backup;
} Pair;
typedef struct __attribute__((aligned(64))) {
    word id,calls,limit,failed_at,successor,last_start;
} Service;
typedef struct {
    Plan jobs[RUN_SLOTS];
    word hz,offline;
#ifdef KEEL_NOTIFICATIONS
    word cpus,idle_ticks,ipi,visits,delay_ms,grace_ms,continuous;
#endif
    Pair pair[CPU_SLOTS+1];
    Service service[SERVICE_SLOTS];
#ifdef KEEL_NOTIFICATIONS
    struct {
        word lock,configured,renewed;
        SystemReport current;
    } budget;
#endif
} Control;
_Static_assert(sizeof(Control)<=SCHEDULE_PAGES*4096,"schedule exceeds shared pages");
static Control *const state=(Control *)POLICY_PAGE;
static Plan *const plans=(Plan *)POLICY_PAGE;
enum { HELD_BACK=CPU_SLOTS, LOG_READY };
#ifdef KEEL_NOTIFICATIONS
#define CORES (state->cpus)
#else
#define CORES CPU_SLOTS
#endif
static inline int acquire(Pair *pair) {
    return !__atomic_exchange_n(&pair->lock,1,__ATOMIC_ACQUIRE);
}
static inline void unlock(Pair *pair) {
    __atomic_store_n(&pair->lock,0,__ATOMIC_RELEASE);
}
void place(word slot,word cursor,word hz,word deferred,word conditional);
void release_group(word delay_ms,word grace_ms);
#ifdef KEEL_NOTIFICATIONS
void system_start(word hz);
void system_request(const word *msg,word quiet);
word dispatch_wait(word cpu,word scan);
void end_wait(word cpu);
int system_empty(void);
#endif
