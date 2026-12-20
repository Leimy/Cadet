#pragma once
// Private, little-endian AArch64 guest / 64-bit host control protocol.
// The request holds a SQLite attempt, a program image and a sealed
// choice. No quote records are exported to a supervisor.
#define NATIVE_HELLO 0x434144455406UL
#define ROUTE_TICKET (~0UL)
#define ROUTE_PREFIX '!'
typedef struct {
    char target[41], allowed[241]; // labels joined by '_' (outside label syntax)
} RouteNames;
typedef struct {
    unsigned long epoch, status, asid, choice, spent, returned, revoked_at, charge_ns;
} RouteReply;
enum { ROUTE_RUNNING=1, ROUTE_ALLOWED, ROUTE_DENIED, ROUTE_REVOKED,
       ROUTE_EXHAUSTED, ROUTE_FAULT, ROUTE_INVALID, ROUTE_UNFUNDED };
enum { PROPOSE_WORK=32, COMMIT_WORK=34 };
