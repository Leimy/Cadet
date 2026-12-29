// Only used by the EL0 paired worker and its Station. The authenticated
// carrier binds both public keys to the job. A Station owns one peer at
// a time, alongside ordinary local clients on a separate port.
#pragma once
#include <stdint.h>

enum { PAIRED_PORT=7003, KEY_OFFER=36, KEY_ACCEPT=52 };
typedef struct {
    uint8_t request[32],reply[32];
    uint32_t count;
    int ready;
} Session;
typedef struct {
    Session session;
    uint8_t secret[32],offer[KEY_OFFER];
} Initiator;
typedef struct {
    Session session;
    uint8_t seed[32];
    uint64_t generation;
} Responder;

int offer(Initiator *c,const uint8_t seed[32],uint8_t *out);
int accept_offer(Responder *s,uint8_t *packet,unsigned size);
int confirm(Initiator *c,const uint8_t *packet,unsigned size);
int seal_record(Session *s,int reply,uint8_t *p,unsigned size);
int open_record(Session *s,int reply,uint8_t *p,unsigned size);
