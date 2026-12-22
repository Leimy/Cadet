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
    word idle_ticks,ipi,visits,delay_ms,grace_ms,continuous;
#endif
    Pair pair[POLICY_SCOPES];
    Service service[SERVICE_SLOTS];
} Control;
_Static_assert(sizeof(Control)<=SCHEDULE_PAGES*4096,"schedule exceeds shared pages");
static Control *const state=(Control *)POLICY_PAGE;
static Plan *const plans=(Plan *)POLICY_PAGE;
enum { HELD_BACK=CORES, LOG_READY };
static inline int acquire(Pair *pair) {
    return !__atomic_exchange_n(&pair->lock,1,__ATOMIC_ACQUIRE);
}
static inline void unlock(Pair *pair) {
    __atomic_store_n(&pair->lock,0,__ATOMIC_RELEASE);
}
void place(word slot,word cursor,word hz,word deferred,word conditional);
void release_group(word delay_ms,word grace_ms);
