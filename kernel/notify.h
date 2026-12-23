#pragma once
#include "ipc.h"

// Cold-boot capabilities. Zero is unbound, n+1 names slot n. Only
// this board's one-shot contexts use these links. No dynamic rebinding.
// Pack four one-based slot indices into the original two words.
#define K_PEERS 4
typedef struct {
    unsigned peer[K_PEERS];
    unsigned long pending,listener;
} Bell;
_Static_assert(sizeof(Bell)==4*sizeof(unsigned long),"notification layout");
static inline int has_peer(const Bell *bell) {
    for (unsigned i=0;i<K_PEERS;i++) if (bell->peer[i]) return 1;
    return 0;
}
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
