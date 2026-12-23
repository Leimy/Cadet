#pragma once
// Private, little-endian AArch64 guest / 64-bit host control protocol.
// The request holds a SQLite attempt, a program image and a sealed
// choice. No quote records are exported to a supervisor.
#include "../kernel/smp.h"
#include "system.h"
#define NATIVE_HELLO 0x43414445540fUL
#define ROUTE_TICKET (~0UL)
// Clerk ACK = positive attempt ID. Completion = ~ID, then 10 words
// including CPU, ASID and the two guest counter samples, followed by
// a count and that many Slice records.
#define CLERK_WORDS 10
#define LIVE_SLOTS 8
#ifdef KEEL_NOTIFICATIONS
// Short, independently charged wakeups can outnumber timer preemptions.
#define MAX_SLICES 160
#define SCHEDULE_PAGES 39
#define RUN_SLOTS (LIVE_SLOTS+4)
#else
// The EL0 policy uses at least 10 ms turns and admits at most 250 ms.
#define MAX_SLICES 32
#define SCHEDULE_PAGES 6
#define RUN_SLOTS LIVE_SLOTS
#endif
#define BATCH_PREFIX '+'
#define RELEASE_PREFIX '='
#define RELEASE_TICKET (~1UL)
#define DEFER (1UL<<63)
typedef struct { unsigned long cpu,start,end,policy,call_start,call_end,
    source,generation,queued_at,miss_mask; } Slice;
// A switched root carries one abandoned (unbilled) interval after the log.
typedef struct {
    unsigned long generation,cpu,start,fenced,left,seq,miss_mask,retired;
} Loss;
#define POLICY_PREFIX '%'
#define BACKUP_PREFIX '&'
// Scope 0 is shared, scope n+1 selects CPU n. Ten installed or standby
// services share a bounded pool with one spare for live replacement.
#define POLICY_SCOPES (MAX_CPUS+1)
#define SERVICE_SLOTS 11
#define BACKUP_TICKET (~5UL)
#define POLICY_TICKET (~2UL)
#define POLICY_ACK (~3UL)
#define POLICY_BILL (~4UL)
#define CAPACITY_TICKET (~6UL)
#define NO_SLOT (~7UL)
#define NETWORK_TICKET (~8UL)
#define NETWORK_PREFIX ':'
#define UDP_PREFIX '~'
#define REFUEL_PREFIX '^'
#define RESUME_PREFIX '*'
#define CLOSE_PREFIX '-'
enum { INSTALLED=1, BUILTIN, NO_CREDIT, BAD_IMAGE, STANDBY, DISARMED, FULL, RETIRED, DEPLETED, FAILED, DEADLINE };
typedef struct { unsigned long id,status,previous,at,live; } Switch;
typedef struct { unsigned long id,status,spent,left,calls,failed_at,successor,last_ticks,last_start; } Bill;
#define WAIT_PREFIX '?'
#define ROUTE_PREFIX '!'
typedef struct {
    char target[41], allowed[241]; // labels joined by '_' (outside label syntax)
} RouteNames;
typedef struct {
    unsigned long epoch, status, asid, choice, spent, returned, revoked_at, charge_ns;
} RouteReply;
enum { ROUTE_RUNNING=1, ROUTE_ALLOWED, ROUTE_DENIED, ROUTE_REVOKED,
       ROUTE_EXHAUSTED, ROUTE_FAULT, ROUTE_INVALID, ROUTE_UNFUNDED, ROUTE_BUSY };
