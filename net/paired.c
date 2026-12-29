// Fixed Noise_KK_25519_ChaChaPoly_BLAKE2b handshake, section 7.4 of
// https://noiseprotocol.org/noise.html. Both static public keys are known
// before boot. No identity, authorization or early data comes from a frame.
#include "paired.h"
#include "monocypher.h"

static const uint8_t zero[32];
static const uint8_t protocol[64]="Noise_KK_25519_ChaChaPoly_BLAKE2b";
static const uint8_t prologue[]="Cadet Station CK2 / Space records";
static void copy_bytes(uint8_t *out,const uint8_t *in,unsigned n) {
    for (unsigned i=0;i<n;i++) out[i]=in[i];
}

// Noise HKDF with two outputs. HMAC-BLAKE2b uses 128-byte pads, a
// 64-byte key, and at most 65 bytes of input here.
static void hmac(uint8_t out[64],const uint8_t key[64],const uint8_t *msg,unsigned n) {
    uint8_t buf[128+65];
    for (unsigned i=0;i<128;i++) buf[i]=0x36^(i<64?key[i]:0);
    copy_bytes(buf+128,msg,n);
    crypto_blake2b(out,64,buf,128+n);
    for (unsigned i=0;i<128;i++) buf[i]^=0x36^0x5c;
    copy_bytes(buf+128,out,64);
    crypto_blake2b(out,64,buf,192);
    crypto_wipe(buf,sizeof buf);
}
static void hkdf(const Handshake *h,const uint8_t *input,unsigned n,
                 uint8_t *first,unsigned size,uint8_t second[32]) {
    uint8_t prk[64],one[65],two[64],label=1;
    hmac(prk,h->chain,input,n);
    hmac(one,prk,&label,1);
    one[64]=2;
    hmac(two,prk,one,65);
    copy_bytes(first,one,size);
    copy_bytes(second,two,32);
    crypto_wipe(prk,64);
    crypto_wipe(one,65);
    crypto_wipe(two,64);
}
static int mix_dh(Handshake *h,const Credentials *k,int ephemeral,const uint8_t peer[32]) {
    uint8_t shared[32];
    if (ephemeral) crypto_x25519(shared,k->seed,peer);
    else identity_agree(k->local,shared,peer);
    if (!crypto_verify32(shared,zero)) return 0;
    hkdf(h,shared,32,h->chain,64,h->key);
    crypto_wipe(shared,32);
    return 1;
}
static void mix_hash(Handshake *h,const uint8_t *data,unsigned n) {
    crypto_blake2b_ctx ctx;
    crypto_blake2b_init(&ctx,64);
    crypto_blake2b_update(&ctx,h->hash,64);
    crypto_blake2b_update(&ctx,data,n);
    crypto_blake2b_final(&ctx,h->hash);
}
static int begin(Handshake *h,const Credentials *k,int responder,const uint8_t *context,unsigned n) {
    const uint8_t *local;
    if (!crypto_verify32(k->seed,zero) || !k->local ||
        !crypto_verify32(k->peer,zero)) return 0;
    local=identity_public(k->local);
    if (!crypto_verify32(local,k->peer)) return 0;
    copy_bytes(h->chain,protocol,64);
    copy_bytes(h->hash,protocol,64);
    mix_hash(h,context,n);
    mix_hash(h,responder?k->peer:local,32);
    mix_hash(h,responder?local:k->peer,32);
    return 1;
}
// One standard IETF ChaChaPoly operation per Noise nonce. The library's
// streaming rekey state is discarded after each independent operation.
static int cipher(int writing,const uint8_t key[32],uint32_t seq,const uint8_t *ad,unsigned length,
                  uint8_t *data,unsigned n,uint8_t tag[16]) {
    crypto_aead_ctx ctx;
    uint8_t nonce[12]={0};
    for (unsigned i=0;i<4;i++) nonce[4+i]=seq>>(8*i);
    crypto_aead_init_ietf(&ctx,key,nonce);
    int ok=1;
    if (writing) crypto_aead_write(&ctx,data,tag,ad,length,data,n);
    else ok=!crypto_aead_read(&ctx,data,tag,ad,length,data,n);
    crypto_wipe(&ctx,sizeof ctx);
    return ok;
}
static int payload(Handshake *h,int writing,uint8_t *p,unsigned n) {
    if (!writing && n) return 0; // never accept early data
    if (!cipher(writing,h->key,0,h->hash,64,p,n,p+n)) return 0;
    // Production handshake payloads are empty. Only the vector writer
    // uses a nonempty payload. Mix ciphertext and its authenticator.
    mix_hash(h,p,n+16);
    return 1;
}
static int first_message(Handshake *h,const Credentials *k,int writing,uint8_t *p,unsigned n) {
    if (writing) crypto_x25519_public_key(p,k->seed);
    mix_hash(h,p,32);
    return mix_dh(h,k,writing,writing?k->peer:p) &&
           mix_dh(h,k,0,k->peer) && payload(h,writing,p+32,n);
}
static int second_message(Handshake *h,const Credentials *k,const uint8_t *remote_e,
                          int writing,uint8_t *p,unsigned n,Session *s) {
    if (writing) crypto_x25519_public_key(p,k->seed);
    mix_hash(h,p,32);
    if (!mix_dh(h,k,1,writing?remote_e:p) ||
        !mix_dh(h,k,writing,writing?k->peer:p) ||
        !payload(h,writing,p+32,n)) return 0;
    hkdf(h,zero,0,s->request,32,s->reply);
    s->count=0;
    s->ready=1;
    return 1;
}

int offer(Initiator *c,const Credentials *keys,uint8_t *out) {
    crypto_wipe(c,sizeof *c);
    c->keys=*keys;
    copy_bytes(out,(const uint8_t *)"CK2?",4);
    return begin(&c->noise,keys,0,prologue,sizeof prologue-1) &&
           first_message(&c->noise,keys,1,out+4,0);
}

int accept_offer(Responder *s,uint8_t *p,unsigned n) {
    if (n!=KEY_OFFER || p[0]!='C' || p[1]!='K' || p[2]!='2' || p[3]!='?' ||
        s->generation==UINT64_MAX) return 0;
    Handshake h;
    int ok=begin(&h,&s->keys,1,prologue,sizeof prologue-1) &&
           first_message(&h,&s->keys,0,p+4,0);
    if (ok) {
        Credentials k=s->keys;
        uint8_t context[48]="Cadet K2";
        ++s->generation;
        for (unsigned i=0;i<8;i++) context[8+i]=s->generation>>(8*i);
        copy_bytes(context+16,p+4,32);
        crypto_blake2b_keyed(k.seed,32,s->keys.seed,32,context,sizeof context);
        p[3]='!';
        ok=second_message(&h,&k,context+16,1,p+4,0,&s->pending);
        crypto_wipe(&k,sizeof k);
    }
    crypto_wipe(&h,sizeof h);
    return ok;
}

int confirm(Initiator *c,const uint8_t *p,unsigned n) {
    uint8_t message[48];
    int ok=!c->session.ready && n==KEY_ACCEPT && p[0]=='C' && p[1]=='K' &&
        p[2]=='2' && p[3]=='!' && crypto_verify32(c->keys.seed,zero);
    if (ok) {
        copy_bytes(message,p+4,sizeof message);
        ok=second_message(&c->noise,&c->keys,0,0,message,0,&c->session);
    }
    crypto_wipe(&c->noise,sizeof c->noise);
    crypto_wipe(&c->keys,sizeof c->keys);
    return ok;
}

// KK message one is replayable. It carries no work. Only a request
// proving possession of the fresh session keys can replace a live peer.
int accept_record(Responder *s,uint8_t *p,unsigned n) {
    if (open_record(&s->pending,0,p,n)) {
        s->session=s->pending;
        crypto_wipe(&s->pending,sizeof s->pending);
        return 1;
    }
    return open_record(&s->session,0,p,n);
}

// Stop-and-wait. Each direction has a distinct key. Never encrypt twice
// at the same counter, even if a caller attempts a second reply.
static int header(Session *s,int reply,uint8_t ad[5]) {
    if (!s->ready || s->ready!=1+reply || (!reply && s->count==UINT32_MAX)) return 0;
    uint32_t next=s->count+!reply;
    ad[0]=0xd1+reply;
    for (int i=0;i<4;i++) ad[1+i]=next>>(24-8*i);
    return 1;
}
static void advance(Session *s,int reply) {
    if (!reply) s->count++;
    s->ready=reply?1:2;
}

// Pack "CS1 <32 hex digits> " into 16 bytes, leaving exactly 21 bytes
// for version/direction, sequence and authenticator. No MTU reduction.
static int digit(uint8_t b) {
    return b>='0' && b<='9'?b-'0':b>='a' && b<='f'?b-'a'+10:-1;
}
int seal_record(Session *s,int reply,uint8_t *p,unsigned n) {
    uint8_t ad[5];
    if (n<38 || n>1472 || !header(s,reply,ad) ||
        p[0]!='C' || p[1]!='S' || p[2]!='1' || p[3]!=' ' || p[36]!=' ') return 0;
    for (int i=15;i>=0;i--) {
        int hi=digit(p[4+i*2]),lo=digit(p[5+i*2]);
        if (hi<0 || lo<0) return 0;
        p[21+i]=hi*16+lo;
    }
    copy_bytes(p,ad,5);
    cipher(1,reply?s->reply:s->request,s->count-reply,ad,5,p+21,n-21,p+5);
    advance(s,reply);
    return 1;
}
int open_record(Session *s,int reply,uint8_t *p,unsigned n) {
    static const char hex[]="0123456789abcdef";
    uint8_t ad[5];
    if (n<38 || n>1472 || !header(s,reply,ad)) return 0;
    for (unsigned i=0;i<5;i++) if (p[i]!=ad[i]) return 0;
    if (!cipher(0,reply?s->reply:s->request,s->count-reply,ad,5,p+21,n-21,p+5)) return 0;
    copy_bytes(p,(const uint8_t *)"CS1 ",4);
    for (unsigned i=0;i<16;i++) {
        uint8_t b=p[21+i];
        p[4+i*2]=hex[b>>4];
        p[5+i*2]=hex[b&15];
    }
    p[36]=' ';
    advance(s,reply);
    return 1;
}
