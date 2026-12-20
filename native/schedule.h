// Two shared EL0 pages. Neither the loaders nor the clerks map them.
#pragma once
#include "route.h"
#include "../kernel/layout.h"
#include "../kernel/ipc.h"
typedef struct {
    word turn,first,quantum,count;
    Slice log[MAX_SLICES];
} Plan;
_Static_assert(sizeof(Plan)*CONTEXTS<=8192,"schedule exceeds two pages");
static Plan *const plans=(Plan *)POLICY_PAGE;
enum { HELD_BACK=CORES, RUNNING, LOG_READY };
void place(word slot,word cursor,word hz,word deferred);
void release_group(void);
