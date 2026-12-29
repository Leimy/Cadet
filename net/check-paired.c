// Run the exact record code linked into both EL0 programs, with disposable
// deterministic fixtures. Model VM replacement by discarding endpoint state.
#include "identity.c"
#include "paired.c"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static const Identity *fixture(unsigned i,const uint8_t secret[32]) {
    static Identity keys[5];
    memcpy(keys[i].secret,secret,32);
    crypto_x25519_public_key(keys[i].public_key,secret);
    return &keys[i];
}

static void decode(uint8_t *to,const char *hex) {
    while (*hex) {
        assert(sscanf(hex,"%2hhx",to)==1);
        hex+=2;
        to++;
    }
}
// Public interoperability fixture, Noise_KK_25519_ChaChaPoly_BLAKE2b
// https://github.com/rweather/noise-c/blob/master/tests/vector/noise-c-basic.txt
static void vector(void) {
    Credentials a,b;
    uint8_t seed[32];
    decode(seed,"e61ef9919cde45dd5f82166404bd08e38bceb5dfdfded0a34c8df7ed542214d1");
    a.local=fixture(0,seed);
    decode(a.seed,"893e28b9dc6ca8d611ab664754b8ceb7bac5117349a4439a6b0569da977c464a");
    decode(a.peer,"31e0303fd6418d2f8c0e78b91f22e8caed0fbe48656dcf4767e4834f701b8f62");
    decode(seed,"4a3acbfdb163dec651dfa3194dece676d437029c62a408b4c5ea9114246e4893");
    b.local=fixture(1,seed);
    decode(b.seed,"bbdb4cdbd309f1a1f2e1456967fe288cadd6f712d65dc7b7793d5e63da6b375b");
    decode(b.peer,"6bc3822a2aa7f4e6981d6538692b3cdf3e6df9eea6ed269eb41d93c22757b75a");
    uint8_t p[64],expect[64],e[32];
    Handshake h;
    Session s;
    assert(begin(&h,&a,0,(const uint8_t *)"Prologue123",11));
    decode(p+32,"4c756477696720766f6e204d69736573");
    assert(first_message(&h,&a,1,p,16));
    decode(expect,"ca35def5ae56cec33dc2036731ab14896bc4c75dbb07a61f879f8e3afa4c7944f79a1d4b21fc3ea4a0c87213b8b4f05921228879fb74ea0d39ffc64619dc9658");
    assert(!memcmp(p,expect,64));
    memcpy(e,p,32);
    decode(p+32,"4d757272617920526f746862617264");
    assert(second_message(&h,&b,e,1,p,15,&s));
    decode(expect,"95ebc60d2b1fa672c1f46a8aa265ef51bfe38e7ccb39ec5be34069f144808843e20b1bf85731f75d7e21b5d54baaa6a1dd8690bb26b34c92c02b152d726c01");
    assert(!memcmp(p,expect,63));
    decode(expect,"449b8bddaf3d2f8999318d213d1db80a90d373bac67ce7aafcc444fc895414a97e82fb7797b2ae85f29199856789e9b8aef2a58faa828267ba4f2b09d89692d3");
    assert(!memcmp(h.hash,expect,64));
    decode(p,"462e20412e20486179656b");
    assert(cipher(1,s.request,0,zero,0,p,11,p+11));
    decode(expect,"25bfaa58833b07cdd6af7c07f2c51daac681a8ac0a02dd373259bd");
    assert(!memcmp(p,expect,27));
    decode(p,"4361726c204d656e676572");
    assert(cipher(1,s.reply,0,zero,0,p,11,p+11));
    decode(expect,"ef586cff556dec8ef0053871ff0d4bf3f2c72e842487ec6d1da69f");
    assert(!memcmp(p,expect,27));
    puts("PASS Noise-C KK handshake, transcript and both transport keys");
}

static Credentials worker(uint8_t boot) {
    Credentials k={.seed={0,boot},.local=fixture(2,(uint8_t[32]){40})};
    crypto_x25519_public_key(k.peer,(uint8_t[32]){80});
    return k;
}
static Responder parent(uint8_t boot) {
    Responder s={.keys={.seed={0,boot},.local=fixture(3,(uint8_t[32]){80})}};
    crypto_x25519_public_key(s.keys.peer,(uint8_t[32]){40});
    return s;
}
static void connect_pair(Initiator *c,Responder *s,uint8_t boot) {
    uint8_t packet[KEY_ACCEPT];
    Credentials k=worker(boot);
    assert(offer(c,&k,packet));
    assert(accept_offer(s,packet,KEY_OFFER));
    assert(confirm(c,packet,KEY_ACCEPT));
    assert(!memcmp(c->session.request,s->pending.request,32));
    assert(!memcmp(c->session.reply,s->pending.reply,32));
    assert(memcmp(c->session.request,c->session.reply,32));
}

// The same storage interface can be exercised without a Mac or a VM.
static uint8_t sector[512],generation;
static int writes,flush_ok=1,entropy_ok=1;
static int read_sector(uint8_t out[512]) {
    memcpy(out,sector,512);
    return 1;
}
static int save_sector(const uint8_t in[512]) {
    writes++;
    if (!flush_ok) return 0;
    memcpy(sector,in,512);
    return 1;
}
static int fill_random(uint8_t out[96]) {
    memset(out,++generation,96);
    return entropy_ok;
}
static void volume_test(void) {
    IdentityDevice dev={read_sector,save_sector,fill_random};
    IdentityGrant g={.unlock={7},.attached=1};
    uint8_t seed[32],pub[32],prev[32],dh[32],again[32];
    assert(!identity_mount(&dev,&g,seed)); // ordinary boot on blank media
    g.create=1;
    g.attached=0;
    assert(!identity_mount(&dev,&g,seed));
    g.attached=1;
    entropy_ok=0;
    assert(!identity_mount(&dev,&g,seed) && !writes);
    entropy_ok=1;
    flush_ok=0;
    assert(!identity_mount(&dev,&g,seed) && writes==1);
    flush_ok=1;
    const Identity *id=identity_mount(&dev,&g,seed);
    assert(id && writes==2);
    memcpy(pub,identity_public(id),32);
    memcpy(prev,seed,32);
    identity_agree(id,dh,(uint8_t[32]){9});
    assert(!memcmp(dh,pub,32) && !memcmp(pub,sector+64,32));
    for (int i=0;i<=480;i++) assert(memcmp(id->secret,sector+i,32));
    assert(!identity_mount(&dev,&g,seed)); // no replacement
    g.create=0;
    g.unlock[0]=8;
    assert(!identity_mount(&dev,&g,seed) && !memcmp(seed,zero,32));
    g.unlock[0]=7;
    for (int i=0;i<512;i++) {
        sector[i]^=1;
        assert(!identity_mount(&dev,&g,seed));
        sector[i]^=1;
    }
    id=identity_mount(&dev,&g,seed);
    assert(id && !memcmp(identity_public(id),pub,32) && memcmp(seed,prev,32));
    identity_agree(id,again,(uint8_t[32]){9});
    assert(!memcmp(dh,again,32) && writes==2);
    puts("PASS identity creation, flush failure, reboot, missing grant, wrong unlock and damaged record");
}

int main(void) {
    volume_test();
    vector();
    Initiator c={0};
    Responder s=parent(1);
    uint8_t body[1472]="CS1 0123456789abcdef0123456789abcdef merge fixture";
    uint8_t old[1472],reply[1472],p[1472];
    Credentials wrong=worker(7);
    wrong.local=fixture(4,(uint8_t[32]){120});
    assert(offer(&c,&wrong,p) && !accept_offer(&s,p,KEY_OFFER));
    wrong=worker(7);
    wrong.peer[1]^=1;
    assert(offer(&c,&wrong,p) && !accept_offer(&s,p,KEY_OFFER));
    wrong=worker(7);
    assert(offer(&c,&wrong,p) && accept_offer(&s,p,KEY_OFFER));
    p[51]^=1;
    assert(!confirm(&c,p,KEY_ACCEPT) && !c.session.ready);
    assert(!offer(&c,&(Credentials){0},p));
    connect_pair(&c,&s,2);
    memcpy(old,body,sizeof old);
    assert(seal_record(&c.session,0,old,sizeof old));
    assert(memcmp(old+37,body+37,13));
    memcpy(p,old,sizeof p);
    assert(accept_record(&s,p,sizeof p));
    assert(!memcmp(p,body,sizeof p));
    assert(!accept_record(&s,old,sizeof old));
    memcpy(reply,p,sizeof reply);
    assert(seal_record(&s.session,1,reply,sizeof reply));
    assert(!seal_record(&s.session,1,p,sizeof p));
    // Lose that reply, reboot just the client. The delayed request
    // and response have the right record number but the wrong keys.
    connect_pair(&c,&s,3);
    assert(!accept_record(&s,old,sizeof old));
    memcpy(p,body,sizeof p);
    assert(seal_record(&c.session,0,p,sizeof p));
    assert(!open_record(&c.session,1,reply,sizeof reply));
    p[5]^=1;
    assert(!accept_record(&s,p,sizeof p));
    p[5]^=1;
    assert(accept_record(&s,p,sizeof p));
    assert(seal_record(&s.session,1,p,sizeof p));
    assert(open_record(&c.session,1,p,sizeof p));
    assert(!memcmp(p,body,sizeof p));
    // A replacement parent has lost its counter. Even an identical
    // client offer now results in different traffic keys.
    s=parent(4);
    assert(!accept_record(&s,old,sizeof old));
    connect_pair(&c,&s,2);
    assert(!accept_record(&s,old,sizeof old));
    // A late hello can create a candidate, never replace an active
    // connection. The existing peer must still complete its next turn.
    for (unsigned n=38;n<=1472;n++) {
        if (n==39) {
            Initiator retry={0};
            Credentials original=worker(2);
            uint8_t packet[KEY_ACCEPT];
            assert(offer(&retry,&original,packet));
            assert(accept_offer(&s,packet,KEY_OFFER));
            assert(s.session.count==1 && s.pending.ready);
        }
        memcpy(p,body,n);
        assert(seal_record(&c.session,0,p,n));
        assert(accept_record(&s,p,n));
        assert(!memcmp(p,body,n));
        p[37]='R';
        assert(seal_record(&s.session,1,p,n));
        assert(open_record(&c.session,1,p,n));
        assert(!memcmp(p,body,37) && p[37]=='R' && !memcmp(p+38,body+38,n-38));
    }
    c.session.count=UINT32_MAX;
    assert(!seal_record(&c.session,0,p,sizeof p));
    puts("PASS paired guest records, all MTU sizes, reboots, late packets and counter limit");
}
