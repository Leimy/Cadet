// Private local persistence link. The network peer can submit only a
// read or a proposed change. Only this actor emits an apply request.
typedef struct { u64 seq,len; u8 data[1472]; } Mail;
extern u64 space_decide(u64,u64,u64,u64,u64,u64);

static unsigned storage(u64 seq,u8 op,const u8 *body,unsigned n,u8 *answer) {
    Mail *out=(Mail *)ABOVE_OUT;
    const volatile Mail *in=(const Mail *)ABOVE_IN;
    out->data[0]=op;
    for (unsigned i=0;i<n;i++) out->data[1+i]=body[i];
    out->len=n+1;
    __atomic_store_n(&out->seq,seq,__ATOMIC_RELEASE);
    while (__atomic_load_n(&in->seq,__ATOMIC_ACQUIRE)!=seq) cadet_wait();
    u64 len=in->len;
    if (!len || len>1472-SPACE_TAG) return 0;
    for (unsigned i=0;i<len;i++) answer[i]=in->data[i];
    return len;
}

static unsigned text(u8 *p,const char *s) {
    unsigned n=0;
    while (*s) p[n++]=*s++;
    return n;
}

static unsigned reconcile(u64 *seq,u8 *body,unsigned n) {
    // Letters, digits and separators in the scalar Space wire format.
    if (n<5 || n>600) return 0;
    for (unsigned i=0;i<n;i++) {
        u8 c=body[i];
        if (!(c>='a' && c<='z') && !(c>='A' && c<='Z') && !(c>='0' && c<='9') &&
            c!=' ' && c!='-' && c!='!' && c!='_') return 0;
    }
    u8 reply[1472];
    unsigned len=storage(++*seq,'?',body,n,reply);
    if (!len) return 0;
    if (reply[0]=='#') {
        // Six fixed-width hexadecimal words from the local row lookup.
        u64 w[6]={0};
        if (len!=97 || n<7 || body[0]!='c') return 0;
        for (unsigned i=0;i<96;i++) {
            u8 c=reply[i+1];
            if (!((c>='0' && c<='9') || (c>='a' && c<='f'))) return 0;
            w[i/16]=16*w[i/16]+(c<='9' ? c-'0' : c-'a'+10);
        }
        switch (space_decide(w[0],w[1],w[2],w[3],w[4],w[5])) {
        case 0: return storage(++*seq,'+',body,n,body);
        case 1: return text(body,"deleted");
        case 2: return text(body,"changed");
        case 3: return text(body,"occupied");
        default: return 0;
        }
    }
    for (unsigned i=0;i<len;i++) body[i]=reply[i];
    return len;
}
