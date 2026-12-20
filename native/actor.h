#pragma once
// Cadet actor ABI 1. A handle is local to this launch.
typedef unsigned long Handle;
typedef struct {
    unsigned long abi, size, ticket, grant_ticks, frequency;
    Handle work;
} Startup;
enum { UNITS=1, RATE=2 };
long cadet_get(Handle work, unsigned key);
// A persistent service suspends here until the next request.
void cadet_yield(unsigned long reply);
void cadet_propose(Handle delegation);
_Noreturn void cadet_redirect(Handle delegation);
_Noreturn void cadet_reply(long value);
long actor(const Startup *start);
