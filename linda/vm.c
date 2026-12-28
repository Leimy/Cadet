// Freestanding Lua 5.4 in a private EL0 image. One trusted chunk per
// boot. No standard libraries, source loader, OS bindings or device maps.
#include <stdarg.h>
#include <stdint.h>
#include <limits.h>
#include <stdio.h>
#include <locale.h>
#include <math.h>
#include <stdlib.h>
#include <lua.h>
#include <string.h>
#include "actor.h"
_Noreturn void policy_fault(unsigned code) { cadet_reply(code); }
extern const char _binary_coordinator_luac_start[], _binary_coordinator_luac_end[];
static const char *reader(lua_State *L, void *p, size_t *len) {
    (void)L;
    if (*(int*)p) { *len=0; return NULL; }
    *(int*)p=1;
    *len=_binary_coordinator_luac_end-_binary_coordinator_luac_start;
    return _binary_coordinator_luac_start;
}
static _Alignas(16) unsigned char arena[1700*1024];
static size_t used;
static void *allocate(void *ud, void *p, size_t old, size_t n) {
    (void)ud;
    if (!n) return NULL;
    if (p && n<=old) return p;
    if (n>sizeof arena-used) return NULL;
    void *q=arena+used;
    used+=(n+15)&~(size_t)15;
    if (p) memcpy(q,p,old);
    return q;
}

// The closed integer profile never needs locale, floating-point math,
// source parsing or exception recovery. Unsupported paths end this actor.
_Noreturn void abort(void) { policy_fault(3); }
double floor(double x) { (void)x; policy_fault(4); }
double pow(double x,double y) { (void)x; (void)y; policy_fault(5); }
double fmod(double x,double y) { (void)x; (void)y; policy_fault(6); }
double frexp(double x,int *p) { (void)x; (void)p; policy_fault(7); }
double ldexp(double x,int p) { (void)x; (void)p; policy_fault(8); }
double strtod(const char *s,char **p) { (void)s; (void)p; policy_fault(9); }
struct lconv *localeconv(void) { policy_fault(10); }
int abs(int n) { if (n==INT_MIN) policy_fault(11); return n<0?-n:n; }
int strcoll(const char *a,const char *b) { return strcmp(a,b); }
char *strcpy(char *d,const char *s) { return memcpy(d,s,strlen(s)+1); }
char *strpbrk(const char *s,const char *set) {
    s+=strcspn(s,set);
    return *s?(char *)s:NULL;
}
int snprintf(char *out,size_t cap,const char *fmt,...) {
    if (strcmp(fmt,LUA_INTEGER_FMT)) policy_fault(12);
    va_list ap;
    va_start(ap,fmt);
    lua_Integer value=va_arg(ap,lua_Integer);
    va_end(ap);
    lua_Unsigned n=value<0?0-(lua_Unsigned)value:(lua_Unsigned)value;
    char scratch[24];
    size_t size=0;
    do { scratch[size++]='0'+n%10; n/=10; } while (n);
    if (value<0) scratch[size++]='-';
    if (size>=cap) policy_fault(13);
    for (size_t i=0;i<size;i++) out[i]=scratch[size-1-i];
    out[size]=0;
    return (int)size;
}

// Each direction has one writer. An owner turn ends at a blocking wait.
// The SPARK owner validates every request before using its own rights.
typedef unsigned long Word;
static Word *const out=(Word *)0x400b2000;
static const Word *const in=(const Word *)0x400b3000;
static Word serial;
static void post(Word op,Word size) {
    out[1]=op;
    out[2]=size;
    __atomic_store_n(out,++serial,__ATOMIC_RELEASE);
    while (__atomic_load_n(in,__ATOMIC_ACQUIRE)!=serial) cadet_wait();
}
static int check(lua_State *L) {
    if (!lua_toboolean(L,1)) policy_fault(20);
    return 0;
}
static int split(lua_State *L) {
    size_t n,m;
    const char *s=lua_tolstring(L,1,&n), *sep=lua_tolstring(L,2,&m);
    if (!s || !sep || m!=1) policy_fault(21);
    lua_newtable(L);
    size_t first=0,index=0;
    for (size_t i=0;i<=n;i++) if (i==n || s[i]==*sep) {
        lua_pushlstring(L,s+first,i-first);
        lua_rawseti(L,-2,++index);
        first=i+1;
    }
    return 1;
}
static int natural(lua_State *L) {
    size_t n;
    const char *s=lua_tolstring(L,1,&n);
    if (!s || !n) policy_fault(22);
    lua_Integer v=0;
    for (size_t i=0;i<n;i++) {
        int d=s[i]-'0';
        if (d<0 || d>9 || v>(LUA_MAXINTEGER-d)/10) policy_fault(23);
        v=v*10+d;
    }
    lua_pushinteger(L,v);
    return 1;
}
// The policy owns private encodings of released lanes. Copy before
// dispatch reuses their slices. Runs are _ + two base62 digits + colour.
extern void paint_pack(const char *,char *,Word *);
static char snapshot[64][1280];
static size_t sizes[64];
static int painting;
static void encode(Word lane) {
    static const char alphabet[]="0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
    char raw[1280];
    for (int i=0;i<128;i++) {
        Word v=in[3+i];
        for (int j=0;j<10;j++,v>>=6) {
            if ((v&63)>=sizeof alphabet-1) policy_fault(31);
            raw[i*10+j]=alphabet[v&63];
        }
    }
    char *p=snapshot[lane-1];
    size_t n=0;
    for (size_t i=0;i<sizeof raw;) {
        size_t k=i+1;
        while (k<sizeof raw && raw[k]==raw[i]) k++;
        size_t run=k-i;
        if (run>4) {
            p[n++]='_'; p[n++]=alphabet[run/62]; p[n++]=alphabet[run%62]; p[n++]=raw[i];
        } else while (i<k) p[n++]=raw[i++];
        i=k;
    }
    // Keep the smaller of the ordinary run encoding and the SPARK
    // palette delta stream. Uncompressible tiles always fit one request.
    char delta[1280];
    Word length;
    paint_pack(raw,delta,&length);
    if (length && length<n) { memcpy(p,delta,length); n=length; }
    sizes[lane-1]=n;
}
// Operation 12 switches from policy to the disk actor. It has no access
// to these private snapshots. A merge reads only committed child rows.
static int project(lua_State *L) {
    size_t a,b;
    const char *child=lua_tolstring(L,1,&a), *parent=lua_tolstring(L,2,&b);
    if (!child || !parent || a!=32 || b!=32) policy_fault(41);
    out[3]=lua_tointeger(L,3); out[4]=lua_tointeger(L,4); out[5]=lua_toboolean(L,5);
    memcpy(out+6,child,32); memcpy(out+10,parent,32);
    post(12,1);
    lua_pushinteger(L,in[2]); return 1;
}
static int append(lua_State *L) {
    Word slot=lua_tointeger(L,1);
    if (!slot || slot>64 || !sizes[slot-1]) policy_fault(42);
    out[3]=lua_tointeger(L,2); out[4]=lua_tointeger(L,3); out[5]=lua_tointeger(L,4);
    out[6]=sizes[slot-1]; memcpy(out+7,snapshot[slot-1],out[6]);
    post(12,2); return 0;
}
static int seal(lua_State *L) {
    post(12,3);
    lua_pushinteger(L,in[2]); return 1;
}
static int fetch(lua_State *L) {
    Word slot=lua_tointeger(L,1);
    if (!slot || slot>64) policy_fault(43);
    out[3]=lua_tointeger(L,2);
    post(12,4);
    if (in[5]<1 || in[5]>1280) policy_fault(44);
    sizes[slot-1]=in[5]; memcpy(snapshot[slot-1],in+6,in[5]);
    for (int i=2;i<=5;i++) lua_pushinteger(L,in[i]);
    return 4;
}
static int query(lua_State *L) {
    size_t n;
    const char *data=lua_tolstring(L,1,&n);
    if (!data || !n || n>1435) policy_fault(24);
    char *body=(char *)(out+3);
    memcpy(body,"CS1 ",4);
    Word id=serial+1;
    for (int i=35;i>=4;i--,id>>=4) body[i]="0123456789abcdef"[id&15];
    body[36]=' ';
    memcpy(body+37,data,n);
    size_t count=0;
    if (lua_gettop(L)>1) {
        // Append only entire rows. Fennel checks exactly these receipts.
        if (!painting || !lua_istable(L,2)) policy_fault(30);
        Word last=lua_rawlen(L,2);
        if (!last || last>32) policy_fault(30);
        for (Word i=1;i<=last;i++) {
            lua_rawgeti(L,2,i);
            lua_rawgeti(L,-1,1);
            lua_rawgeti(L,-2,2);
            size_t m;
            const char *row=lua_tolstring(L,-2,&m);
            Word lane=lua_tointeger(L,-1);
            if (!row || !lane || lane>64 || !sizes[lane-1]) policy_fault(32);
            size_t z=sizes[lane-1];
            if (n+(count!=0)+m+z>1435) policy_fault(30);
            if (count++) body[37+n++]=';';
            memcpy(body+37+n,row,m); n+=m;
            memcpy(body+37+n,snapshot[lane-1],z); n+=z;
            lua_pop(L,3);
        }
        if (!count) policy_fault(30);
    }
    post(count && lua_toboolean(L,3) ? 11 : 2,n+37);
    if (in[2]<=37 || in[2]>1472 || memcmp(body,in+3,37)) policy_fault(25);
    lua_pushlstring(L,(const char *)(in+3)+37,in[2]-37);
    if (count) { lua_pushinteger(L,count); return 2; }
    return 1;
}
static size_t vector(lua_State *L,size_t max) {
    size_t n=lua_rawlen(L,1);
    if (!lua_istable(L,1) || !n || n>max) policy_fault(26);
    for (size_t i=1;i<=n;i++) {
        lua_rawgeti(L,1,i);
        if (!lua_isinteger(L,-1)) policy_fault(27);
        out[2+i]=lua_tointeger(L,-1);
        lua_pop(L,1);
    }
    return n;
}
static int ready(lua_State *L) { (void)L; post(1,0); return 0; }
static int scene(lua_State *L) { post(10,vector(L,258)); return 0; }
static int viewport(lua_State *L) { post(9,vector(L,3)); return 0; }
static int launch(lua_State *L) { post(3,vector(L,32)); return 0; }
static int join(lua_State *L) {
    // Fennel lends slots from the top of its free list. Never write
    // more snapshots than the caller has space to retain.
    if (painting && !lua_istable(L,1)) policy_fault(32);
    Word available=painting ? lua_rawlen(L,1) : 32;
    if (!available || available>64) policy_fault(32);
    Word limit=available>32 ? 32 : available;
    int poll=painting && lua_toboolean(L,2);
    post(4,painting ? 2*limit+poll : 0);
    Word count=in[2], rows[32];
    if ((!poll && !count) || count>limit) policy_fault(28);
    lua_createtable(L,count,0);
    for (Word i=0;i<count;i++) {
        Word v=in[3+i];
        if (!painting) {
            lua_pushinteger(L,v);
            lua_rawseti(L,-2,i+1);
        } else {
            // Trace high bits are the guest-local completion timestamp.
            Word j=i;
            while (j && rows[j-1]>v) { rows[j]=rows[j-1]; j--; }
            rows[j]=v;
        }
    }
    if (painting) {
        for (Word i=0;i<count;i++) {
            Word lane=(rows[i]>>8)&63;
            if (!lane || lane>32) policy_fault(32);
            post(8,lane);
            lua_rawgeti(L,1,available-i);
            Word slot=lua_tointeger(L,-1);
            lua_pop(L,1);
            if (!slot || slot>64) policy_fault(32);
            encode(slot);
            lua_pushinteger(L,(rows[i]&16383) + sizes[slot-1]*16384);
            lua_rawseti(L,-2,i+1);
        }
    }
    return 1;
}
static int sleep_ms(lua_State *L) {
    if (!lua_isinteger(L,1)) policy_fault(29);
    post(7,lua_tointeger(L,1));
    return 0;
}
static int done(lua_State *L) {
    if (painting) {
        Word stats=0;
        for (int i=6;i>=2;i--) {
            Word v=lua_tointeger(L,i);
            if (v>240) policy_fault(45);
            stats=stats*256+v;
        }
        out[243]=stats;
    }
    post(5,lua_rawlen(L,1) ? vector(L,240) : 0);
    return 0;
}
static int report(lua_State *L) { post(6,vector(L,240)); return 0; }

__attribute__((section(".text.main_entry"),noreturn))
void sql_main(const Startup *start) {
    lua_State *L=lua_newstate(allocate,NULL);
    int read=0;
    if (!L || lua_load(L,reader,&read,"=farm","b")!=LUA_OK) policy_fault(1);
    lua_call(L,0,1);
    lua_newtable(L);
#define METHOD(x) lua_pushcfunction(L,x); lua_setfield(L,-2,#x)
    METHOD(scene); METHOD(viewport); METHOD(query); METHOD(check); METHOD(split); METHOD(natural);
    METHOD(sleep_ms); METHOD(ready); METHOD(launch); METHOD(join); METHOD(done); METHOD(report);
    lua_pushlstring(L,(const char *)(in+3),32); lua_setfield(L,-2,"space");
    lua_pushinteger(L,start->ticket); lua_setfield(L,-2,"width");
    painting=in[7]>=3;
    if (in[7]>=4) {
        METHOD(project); METHOD(append); METHOD(seal); METHOD(fetch);
        lua_pushlstring(L,(const char *)(in+8),32); lua_setfield(L,-2,"child");
    }
    lua_pushinteger(L,in[7]); lua_setfield(L,-2,"split_wave");
    lua_pushinteger(L,start->work); lua_setfield(L,-2,"total");
    lua_call(L,1,0);
    policy_fault(2);
}
