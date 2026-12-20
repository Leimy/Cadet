#pragma once
// Private, little-endian AArch64 guest / 64-bit host control protocol.
// The request holds a SQLite attempt, a program image and a sealed
// choice. No quote records are exported to a supervisor.
#define NATIVE_HELLO 0x434144455407UL
#define ROUTE_TICKET (~0UL)
// Clerk ACK = positive attempt ID. Completion = ~ID, then 10 words
// including CPU, ASID and the two guest counter samples, followed by
// a count and that many [cpu, start, finish] triples.
#define CLERK_WORDS 10
#define LIVE_SLOTS 8
// The EL0 policy uses 10 ms turns and admits at most 250 ms.
#define MAX_SLICES 32
#define BATCH_PREFIX '+'
#define RELEASE_PREFIX '='
#define RELEASE_TICKET (~1UL)
#define DEFER (1UL<<63)
typedef struct { unsigned long cpu,start,end; } Slice;
#define WAIT_PREFIX '?'
#define ROUTE_PREFIX '!'
typedef struct {
    char target[41], allowed[241]; // labels joined by '_' (outside label syntax)
} RouteNames;
typedef struct {
    unsigned long epoch, status, asid, choice, spent, returned, revoked_at, charge_ns;
} RouteReply;
enum { ROUTE_RUNNING=1, ROUTE_ALLOWED, ROUTE_DENIED, ROUTE_REVOKED,
       ROUTE_EXHAUSTED, ROUTE_FAULT, ROUTE_INVALID, ROUTE_UNFUNDED };
