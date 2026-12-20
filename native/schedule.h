// Shared by the trusted EL0 dispatch loop and transport only.
#pragma once
#include "route.h"
#include "../kernel/layout.h"
#include "../kernel/ipc.h"
typedef struct {
    word turn,first,quantum,count,conditional;
    Slice log[MAX_SLICES];
} Plan;
typedef struct {
    Plan jobs[LIVE_SLOTS];
    word lock,current,backup,hz;
    struct { word id,calls,limit,failed_at,successor; } service[SERVICE_SLOTS];
} Control;
_Static_assert(sizeof(Control)<=12288,"schedule exceeds three pages");
static Control *const state=(Control *)POLICY_PAGE;
static Plan *const plans=(Plan *)POLICY_PAGE;
enum { HELD_BACK=CORES, RUNNING, LOG_READY };
static inline int acquire(void) {
    return !__atomic_exchange_n(&state->lock,1,__ATOMIC_ACQUIRE);
}
static inline void unlock(void) {
    __atomic_store_n(&state->lock,0,__ATOMIC_RELEASE);
}
void place(word slot,word cursor,word hz,word deferred,word conditional);
void release_group(void);
