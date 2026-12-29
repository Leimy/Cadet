// Board adapter for the EL0 identity Space. The SPARK block driver
// owns the two DMA pages. Only sealed sectors use its staging buffer.
#include "paired.h"
#include "monocypher.h"
extern unsigned long guest_entropy(void);
extern unsigned long local_sectors(unsigned long op,unsigned long sector,unsigned long n);
static volatile uint8_t *const scratch=(volatile uint8_t *)(0x40100000UL+1280+32);
static int read_snapshot(uint8_t *out) {
    if (!local_sectors(0,0,1)) return 0;
    for (int i=0;i<512;i++) out[i]=scratch[i];
    return 1;
}
static int commit(const uint8_t *in) {
    for (int i=0;i<512;i++) scratch[i]=in[i];
    return local_sectors(1,0,1) && local_sectors(4,0,0);
}
static int random_bytes(uint8_t *out) {
    if (!guest_entropy()) return 0;
    volatile uint8_t *pool=(volatile uint8_t *)0x400b6200UL;
    for (int i=0;i<96;i++) {
        out[i]=pool[i];
        pool[i]=0;
    }
    return 1;
}
static const IdentityDevice station_device={read_snapshot,commit,random_bytes};
int station_mount(Credentials *keys,const IdentityGrant *grant) {
    keys->local=identity_mount(&station_device,grant,keys->seed);
    for (int i=0;i<32;i++) keys->peer[i]=grant->peer[i];
    // The actor owns its writable startup copy. Forget the launch grant.
    crypto_wipe((void *)grant,sizeof *grant);
    return keys->local!=0;
}
