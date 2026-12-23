#pragma once
// Private REPL / worker / resident EL0 protocol. Units are guest counter
// ticks. Both endpoints use little-endian 64-bit words.
#define SYSTEM_PREFIX '#'
#define SYSTEM_TICKET (~9UL)
#define SYSTEM_WAKE (~10UL)
#define SYSTEM_BLOCKED (~11UL)
enum { SYS_READ, SYS_REFUEL }; // larger values give the period for initial setup
enum { SYS_OK, SYS_SET, SYS_RENEWED, SYS_ACTIVE, SYS_REPEAT, SYS_STALE,
       SYS_EMPTY, SYS_CONFIGURED };
typedef struct {
    unsigned long operation,service,reserve,initial;
} SystemRequest;
typedef struct {
    unsigned long status,at,quiet,timed;
    unsigned long epoch,period,until,service,reserve,left,reserve_left;
    unsigned long spent,reserve_spent,overrun,reserve_overrun;
    unsigned long turns,waiters,waits,renewals;
} SystemReport;
