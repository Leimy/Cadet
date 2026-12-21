#pragma once
#include "ipc.h"

// Cold-boot capabilities. Zero is unbound, n+1 names slot n. Only
// this board's one-shot contexts use these links. No dynamic rebinding.
typedef struct {
    unsigned long peer[2],pending;
} Bell;
typedef struct {
    Bell bell[CONTEXTS];
    unsigned long distributor,line,owner,interrupts;
} Notifications;
extern Notifications notices;
