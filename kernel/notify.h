#pragma once
#include "ipc.h"

// Cold-boot capabilities. Zero is unbound, n+1 names slot n. Only
// this board's one-shot contexts use these links. No dynamic rebinding.
typedef struct {
    unsigned long peer[2],pending,listener;
} Bell;
// The actor line has a one-based owner. The issuer has a separate
// line with no actor target. Both are immutable after boot.
typedef struct {
    unsigned long id,owner,count,quiet;
} Irq;
typedef struct {
    Bell bell[CONTEXTS];
    struct { unsigned long state,received,since; } cpu[MAX_CPUS];
    Irq lines[K_LINES];
    unsigned long distributor,timed,cpus;
} Notifications;
extern Notifications notices;
