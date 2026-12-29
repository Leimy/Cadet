#pragma once
#include <stdint.h>
// Private, immutable identity Space. Only the public view and the right
// to do a Noise DH step are exported. The store never sees cleartext.
typedef struct Identity Identity;
typedef struct {
    uint8_t unlock[32],peer[32];
    uint64_t create,attached;
} IdentityGrant;
typedef struct {
    int (*read)(uint8_t snapshot[512]);
    int (*commit)(const uint8_t snapshot[512]);
    int (*entropy)(uint8_t random[96]);
} IdentityDevice;
const Identity *identity_mount(const IdentityDevice *device,const IdentityGrant *grant,
                               uint8_t session_seed[32]);
const uint8_t *identity_public(const Identity *space);
void identity_agree(const Identity *space,uint8_t shared[32],const uint8_t peer[32]);
