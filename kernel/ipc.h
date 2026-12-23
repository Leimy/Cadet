#pragma once
// Endpoint selectors. The caller's frame determines its authority.
#define CONTEXTS 23
#include "smp.h"
#ifdef KEEL_NOTIFICATIONS
#define CPU_SLOTS MAX_CPUS
#else
#define CPU_SLOTS 4
#endif
enum { K_CLOCK=1, K_LOAD, K_POST, K_WITHDRAW, K_RUN, K_FETCH, K_EVENT,
       K_READY, K_REPLY, K_RELEASE, K_READ, K_STOP, K_PUMP, K_YIELD, K_PEEK, K_CALL, K_RETIRE, K_FENCE, K_RUN_SAVED,
       K_WAIT, K_SIGNAL, K_REARM, K_IDLE, K_BALANCE, K_INTERRUPTS, K_ROUTE, K_RENEW, K_BEGIN=32, K_COMMIT=34 };
enum { K_ONCE, K_CONDITIONAL, K_SERVICE, K_RENEWABLE };
// K_BALANCE returns zero during a transition, or K_EMPTY for a frozen frame.
#define K_EMPTY (~0UL)
enum { K_MISSED, K_PAUSED, K_FINISHED, K_FENCED };
enum { K_OK, K_TIMEOUT, K_FAULT, K_REJECTED, K_ALLOW, K_DENY, K_REVOKED, K_DEADLINE };

// K_IDLE accepts a nonblocking scan (0), a relative timeout, or no alarm.
#define K_INDEFINITE (~0UL)
// K_INTERRUPTS counters for the issuer. K_QUIET is the common untimed
// wait in counter ticks just before the selected device interrupted.
enum { K_IPIS, K_IRQS, K_QUIET, K_TIMED_WAITS };
enum { K_ACTOR_LINE, K_ISSUER_LINE, K_LINES };
