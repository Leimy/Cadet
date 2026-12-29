// One pinned peer per EL0 transport. Only public keys cross at enrollment.
#pragma once
#include "identity.h"

enum { PAIRED_PORT=7003, KEY_OFFER=52, KEY_ACCEPT=52 };
typedef struct {
    uint8_t seed[32],peer[32];
    const Identity *local;
} Credentials;
_Static_assert(sizeof(IdentityGrant)==80,"UDP startup page");
int station_mount(Credentials *keys,const IdentityGrant *grant);
typedef struct {
    uint8_t request[32],reply[32];
    uint32_t count;
    int ready;
} Session;
typedef struct {
    uint8_t chain[64],hash[64],key[32];
} Handshake;
typedef struct {
    Session session;
    Handshake noise;
    Credentials keys;
} Initiator;
typedef struct {
    Session session,pending;
    Credentials keys;
    uint64_t generation;
} Responder;

int offer(Initiator *c,const Credentials *keys,uint8_t *out);
int accept_offer(Responder *s,uint8_t *packet,unsigned size);
int confirm(Initiator *c,const uint8_t *packet,unsigned size);
int accept_record(Responder *s,uint8_t *packet,unsigned size);
int seal_record(Session *s,int reply,uint8_t *p,unsigned size);
int open_record(Session *s,int reply,uint8_t *p,unsigned size);
