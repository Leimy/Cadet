#pragma once
// Fixed endpoints in the four-CPU image. Parameters travel in x0..x5.
enum { K_CLOCK=1, K_LOAD, K_POST, K_WITHDRAW, K_OFFER, K_FETCH, K_EVENT,
       K_READY, K_REPLY, K_RELEASE, K_READ, K_STOP, K_BEGIN=32, K_COMMIT=34 };
enum { K_OK, K_TIMEOUT, K_FAULT, K_REJECTED, K_ALLOW, K_DENY, K_REVOKED };
