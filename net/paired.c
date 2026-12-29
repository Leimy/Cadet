// Paired Space records. No disk, timer, network, or kernel dependencies.
#include "paired.h"
#include "monocypher.h"

static const uint8_t zero[32];
static void copy_bytes(uint8_t *out,const uint8_t *in,unsigned n) {
    for (unsigned i=0;i<n;i++) out[i]=in[i];
}
static int derive(Session *s,const uint8_t secret[32],const uint8_t *client,
                  const uint8_t *server,int responding) {
    uint8_t shared[32],keys[64],context[80]="Cadet Space v1";
    crypto_x25519(shared,secret,responding?client:server);
    if (!crypto_verify32(shared,zero)) return 0;
    copy_bytes(context+16,client,32);
    copy_bytes(context+48,server,32);
    crypto_blake2b_keyed(keys,64,shared,32,context,sizeof context);
    crypto_wipe(shared,32);
    copy_bytes(s->request,keys,32);
    copy_bytes(s->reply,keys+32,32);
    crypto_wipe(keys,64);
    s->count=0;
    return 1;
}

int offer(Initiator *c,const uint8_t seed[32],uint8_t *out) {
    if (!crypto_verify32(seed,zero)) return 0;
    crypto_wipe(c,sizeof *c);
    copy_bytes(c->secret,seed,32);
    copy_bytes(c->offer,(const uint8_t *)"CK1?",4);
    crypto_x25519_public_key(c->offer+4,c->secret);
    copy_bytes(out,c->offer,KEY_OFFER);
    return 1;
}

int accept_offer(Responder *s,uint8_t *p,unsigned n) {
    if (n!=KEY_OFFER || p[0]!='C' || p[1]!='K' || p[2]!='1' || p[3]!='?' ||
        !crypto_verify32(s->seed,zero) || s->generation==UINT64_MAX) return 0;
    uint8_t secret[32],pub[32],context[48]="Cadet K1";
    ++s->generation;
    for (unsigned i=0;i<8;i++) context[8+i]=s->generation>>(8*i);
    copy_bytes(context+16,p+4,32);
    crypto_blake2b_keyed(secret,32,s->seed,32,context,sizeof context);
    crypto_x25519_public_key(pub,secret);
    int ok=derive(&s->session,secret,p+4,pub,1);
    crypto_wipe(secret,32);
    if (!ok) return 0;
    p[3]='!';
    copy_bytes(p+4,pub,32);
    // Reply nonce zero is reserved for key confirmation.
    crypto_aead_lock(p+KEY_OFFER,p+KEY_OFFER,s->session.reply,zero,p,KEY_OFFER,zero,0);
    s->session.ready=1;
    return 1;
}

int confirm(Initiator *c,const uint8_t *p,unsigned n) {
    uint8_t unused;
    int ok=!c->session.ready && n==KEY_ACCEPT && p[0]=='C' && p[1]=='K' &&
        p[2]=='1' && p[3]=='!' && crypto_verify32(c->secret,zero) &&
        derive(&c->session,c->secret,c->offer+4,p+4,0) &&
        !crypto_aead_unlock(&unused,p+KEY_OFFER,c->session.reply,zero,p,KEY_OFFER,zero,0);
    crypto_wipe(c->secret,32);
    if (ok) c->session.ready=1;
    return ok;
}

// Stop-and-wait. Each direction has a distinct key. Never encrypt twice
// at the same counter, even if a caller attempts a second reply.
static int header(Session *s,int reply,uint8_t ad[5],uint8_t nonce[24]) {
    if (!s->ready || s->ready!=1+reply || (!reply && s->count==UINT32_MAX)) return 0;
    uint32_t next=s->count+!reply;
    ad[0]=0xd1+reply;
    for (int i=0;i<4;i++) nonce[i]=ad[1+i]=next>>(24-8*i);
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
    uint8_t ad[5],nonce[24]={0};
    if (n<38 || n>1472 || !header(s,reply,ad,nonce) ||
        p[0]!='C' || p[1]!='S' || p[2]!='1' || p[3]!=' ' || p[36]!=' ') return 0;
    for (int i=15;i>=0;i--) {
        int hi=digit(p[4+i*2]),lo=digit(p[5+i*2]);
        if (hi<0 || lo<0) return 0;
        p[21+i]=hi*16+lo;
    }
    copy_bytes(p,ad,5);
    crypto_aead_lock(p+21,p+5,reply?s->reply:s->request,nonce,ad,5,p+21,n-21);
    advance(s,reply);
    return 1;
}
int open_record(Session *s,int reply,uint8_t *p,unsigned n) {
    static const char hex[]="0123456789abcdef";
    uint8_t ad[5],nonce[24]={0};
    if (n<38 || n>1472 || !header(s,reply,ad,nonce)) return 0;
    for (unsigned i=0;i<5;i++) if (p[i]!=ad[i]) return 0;
    if (crypto_aead_unlock(p+21,p+5,reply?s->reply:s->request,nonce,ad,5,p+21,n-21)) return 0;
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
