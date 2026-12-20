#pragma once
// Endpoint selectors. The caller's frame determines its authority.
#define CONTEXTS 11
#define CORES 4
enum { K_CLOCK=1, K_LOAD, K_POST, K_WITHDRAW, K_RUN, K_FETCH, K_EVENT,
       K_READY, K_REPLY, K_RELEASE, K_READ, K_STOP, K_PUMP, K_YIELD, K_PEEK, K_CALL, K_RETIRE, K_BEGIN=32, K_COMMIT=34 };
enum { K_ONCE, K_CONDITIONAL, K_SERVICE };
enum { K_MISSED, K_PAUSED, K_FINISHED };
enum { K_OK, K_TIMEOUT, K_FAULT, K_REJECTED, K_ALLOW, K_DENY, K_REVOKED, K_DEADLINE };
