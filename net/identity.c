// Portable one-revision Space. Canonical bytes, no native integers or
// pointers on disk. The public projection is authenticated as AD.
#include "identity.h"
#include "monocypher.h"
struct Identity { uint8_t secret[32],public_key[32]; };
static Identity mounted;
static const uint8_t schema[64]="Cadet:identity\0revision=1\0algorithm=X25519\0public\0use:noise-kk";
static const uint8_t zeros[32];
static void copy(uint8_t *dst,const uint8_t *src,unsigned n) {
    for (unsigned i=0;i<n;i++) dst[i]=src[i];
}
static int open_space(Identity *id,const IdentityDevice *dev,const IdentityGrant *g,
                      const uint8_t random[96]) {
    uint8_t record[512];
    // schema | public | nonce | reserved | tag | ciphertext
    uint8_t *pub=record+64,*nonce=record+96,*tag=record+464,*cipher=record+480;
    if (!dev->read(record)) return 0;
    if (g->create) {
        for (unsigned i=0;i<512;i++) if (record[i]) return 0;
        copy(record,schema,sizeof schema);
        copy(nonce,random+64,24);
        // The entropy buffer itself is never the Station private key.
        crypto_blake2b(id->secret,32,random+32,32);
        crypto_x25519_public_key(pub,id->secret);
        crypto_aead_lock(cipher,tag,g->unlock,nonce,record,464,id->secret,32);
        crypto_wipe(id,sizeof *id);
        if (!dev->commit(record) || !dev->read(record)) return 0;
    }
    for (unsigned i=0;i<sizeof schema;i++) if (record[i]!=schema[i]) return 0;
    if (crypto_aead_unlock(id->secret,tag,g->unlock,nonce,record,464,cipher,32)) return 0;
    crypto_x25519_public_key(id->public_key,id->secret);
    return !crypto_verify32(id->public_key,pub);
}

const Identity *identity_mount(const IdentityDevice *dev,const IdentityGrant *g,uint8_t seed[32]) {
    uint8_t random[96];
    crypto_wipe(&mounted,sizeof mounted);
    crypto_wipe(seed,32);
    int ok=g->attached==1 && g->create<=1 && crypto_verify32(g->unlock,zeros) &&
           dev->entropy(random) && crypto_verify32(random,zeros) &&
           crypto_verify32(random+32,zeros) && open_space(&mounted,dev,g,random);
    if (ok) copy(seed,random,32);
    else crypto_wipe(&mounted,sizeof mounted);
    crypto_wipe(random,sizeof random);
    return ok?&mounted:0;
}
const uint8_t *identity_public(const Identity *id) { return id->public_key; }
void identity_agree(const Identity *id,uint8_t shared[32],const uint8_t peer[32]) {
    crypto_x25519(shared,id->secret,peer);
}
