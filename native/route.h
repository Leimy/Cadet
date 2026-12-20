#pragma once
// Private, little-endian AArch64 guest / 64-bit host control protocol.
// Normal SQLite attempts have positive signed IDs. The control frame is
// separate from a paid execution and carries no work values or executable.
#define NATIVE_HELLO 0x434144455405UL
#define ROUTE_TICKET (~0UL)
#define ROUTE_PREFIX '!'
typedef struct {
    char target[41], allowed[241]; // labels joined by '_' (outside label syntax)
} RouteNames;
typedef struct { unsigned long epoch, revoke; } RouteFinish;
typedef struct { unsigned long epoch, status, asid, choice; } RouteReply;
enum { ROUTE_RUNNING=1, ROUTE_ALLOWED, ROUTE_DENIED, ROUTE_REVOKED };
enum { PROPOSE_WORK=32, WAIT_WORK, COMMIT_WORK };
