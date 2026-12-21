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
// Optional boot-bound notifications. A wake is a hint to recheck all sources.
void cadet_wait(void);
void cadet_signal(unsigned port);
void cadet_rearm(void);
void cadet_propose(Handle delegation);
_Noreturn void cadet_redirect(Handle delegation);
_Noreturn void cadet_reply(long value);
long actor(const Startup *start);
