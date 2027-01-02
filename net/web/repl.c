// User-mode Lua port for the Fennel shell. The only external calls are
// notifications and waits. The two RPC pages are private to the Space.
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <locale.h>
#include <math.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include <sqlite3.h>
#include "actor.h"

typedef unsigned long Word;
static const Word *const input=(const Word *)0x400b0000;
static Word *const output=(Word *)0x400b1000;
static Word *const request=(Word *)0x400b2000;
static const Word *const reply=(const Word *)0x400b3000;
static Word line=1, sequence, used;
static int clipped;
static void await(const Word *slot,Word ticket) {
    while (__atomic_load_n(slot,__ATOMIC_ACQUIRE)!=ticket) cadet_wait();
}
void console_write(const char *text,Word n) {
    if (n>4048-used) { n=4048-used; clipped=1; }
    memcpy((char *)(output+2)+used,text,n);
    used+=n;
}
static void finish(const char *prompt) {
    char *dst=(char *)(output+2)+used;
    if (clipped) { memcpy(dst,"[truncated]\n",12); dst+=12; }
    memcpy(dst,prompt,3);
    output[1]=(Word)(dst-(char *)(output+2))+3;
    __atomic_store_n(output,line,__ATOMIC_RELEASE);
    used=clipped=0;
}
static _Noreturn void fail(const char *why) {
    console_write("REPL stopped: ",14);
    console_write(why,strlen(why));
    finish("\n! ");
    for (;;) cadet_wait();
}
static int readline(lua_State *L) {
    const char *prompt=luaL_checkstring(L,1);
    finish(!strcmp(prompt,".. ")?".. ":">> ");
    await(input,++line);
    Word n=input[1];
    if (n>2048) fail("line length");
    lua_pushlstring(L,(const char *)(input+2),n);
    return 1;
}
static int exchange(lua_State *L) {
    size_t n;
    const char *payload=luaL_checklstring(L,1,&n);
    if (n!=142*8) return luaL_error(L,"invalid Space request");
    memcpy(request+1,payload,n);
    __atomic_store_n(request,++sequence,__ATOMIC_RELEASE);
#ifndef CADET_DESKTOP
    cadet_signal(0);
#endif
    await(reply,sequence);
    lua_pushinteger(L,reply[143]);
    lua_pushlstring(L,(const char *)(reply+1),n);
    return 2;
}
#ifdef CADET_DESKTOP
// The issuer snapshots these counters after the display workers settle.
static int desktop_snapshot(lua_State *L) {
    lua_pushlstring(L,(const char *)(input+264),19*sizeof(Word));
    return 1;
}
#endif
static int write_text(lua_State *L) {
    size_t n;
    for (int i=1;i<=lua_gettop(L);i++) {
        const char *s=luaL_checklstring(L,i,&n);
        console_write(s,n);
    }
    return 0;
}

// Reuse the freestanding SQLite port's bounded allocator, decimal
// conversion and formatter. No database is opened or VFS registered.
static _Alignas(16) unsigned char heap[1664*1024];
int sqlite3_os_init(void) { return SQLITE_OK; }
int sqlite3_os_end(void) { return SQLITE_OK; }
static void *allocate(void *ctx,void *ptr,size_t old,size_t size) {
    (void)ctx; (void)old;
    if (!size) { sqlite3_free(ptr); return NULL; }
    if (size>sizeof heap) return NULL;
    return sqlite3_realloc(ptr,(int)size);
}
extern int sqlite3AtoF(const char *,double *);
double strtod(const char *s,char **end) {
    double d=0;
    int ok=sqlite3AtoF(s,&d)>0;
    if (end) *end=(char *)s+(ok?strlen(s):0);
    return ok?d:0;
}
int snprintf(char *out,size_t cap,const char *fmt,...) {
    if (!cap || cap>INT32_MAX) return -1;
    va_list args;
    va_start(args,fmt);
    sqlite3_vsnprintf((int)cap,out,fmt,args);
    va_end(args);
    return (int)strlen(out);
}
struct lconv *localeconv(void) {
    static struct lconv locale={.decimal_point="."};
    return &locale;
}
_Noreturn void abort(void) { fail("abort"); }
int abs(int n) { if (n==INT32_MIN) fail("abs"); return n<0?-n:n; }
int strcoll(const char *a,const char *b) { return strcmp(a,b); }
void *memchr(const void *s,int c,size_t n) {
    const unsigned char *p=s;
    while (n--) { if (*p==(unsigned char)c) return (void *)p; ++p; }
    return NULL;
}
char *strcpy(char *d,const char *s) { return memcpy(d,s,strlen(s)+1); }
char *strpbrk(const char *s,const char *set) {
    s+=strcspn(s,set);
    return *s?(char *)s:NULL;
}
static int floor_fn(lua_State *L) {
    double d=floor(luaL_checknumber(L,1));
    if (d>=-0x1p63 && d<0x1p63) lua_pushinteger(L,(lua_Integer)d);
    else lua_pushnumber(L,d);
    return 1;
}
double floor(double d) {
    if (!(d>-0x1p52 && d<0x1p52)) return d;
    double t=(double)(int64_t)d;
    return t>d?t-1:t;
}
double pow(double x,double y) {
    if (!(y>=-0x1p31 && y<=0x1p31) || y!=floor(y)) return NAN;
    double r=1;
    for (Word n=(Word)fabs(y);n;n>>=1,x*=x) if (n&1) r*=x;
    return y<0?1/r:r;
}
double fmod(double x,double y) {
    double a=fabs(x), b=fabs(y);
    if (!(b>0 && a<INFINITY)) return NAN;
    if (a<b) return x;
    while (b<=a*0.5) b*=2;
    while (b>=fabs(y)) { if (a>=b) a-=b; b*=0.5; }
    return x<0?-a:a;
}
double ldexp(double x,int e) { return x*pow(2,e); }
double frexp(double d,int *e) {
    *e=0;
    if (d!=0 && fabs(d)<INFINITY) {
        while (fabs(d)>=1) { d*=0.5; ++*e; }
        while (fabs(d)<0.5) { d*=2; --*e; }
    }
    return d;
}
extern const char _binary_start_luac_start[],_binary_start_luac_end[];
extern const char _binary_site_fnl_start[],_binary_site_fnl_end[];
static int panic(lua_State *L) { fail(lua_tostring(L,-1)); }
__attribute__((section(".text.main_entry"),noreturn))
void sql_main(const Startup *start) {
    (void)start;
    await(input,line);
    sqlite3_mem_methods allocator;
    if (sqlite3_config(SQLITE_CONFIG_HEAP,heap,(int)sizeof heap,16) ||
        sqlite3_config(SQLITE_CONFIG_GETMALLOC,&allocator) ||
        allocator.xInit(allocator.pAppData)) fail("heap");
    lua_State *L=lua_newstate(allocate,NULL);
    if (!L) fail("Lua");
    lua_atpanic(L,panic);
    const luaL_Reg libs[]={{"_G",luaopen_base},{"string",luaopen_string},
        {"table",luaopen_table},{"utf8",luaopen_utf8},{"debug",luaopen_debug},{NULL,NULL}};
    for (const luaL_Reg *lib=libs;lib->name;lib++) {
        luaL_requiref(L,lib->name,lib->func,1);
        lua_pop(L,1);
    }
    lua_register(L,"exchange",exchange);
#ifdef CADET_DESKTOP
    lua_register(L,"desktop_snapshot",desktop_snapshot);
#endif
    lua_register(L,"readline",readline);
    lua_register(L,"write",write_text);
    lua_register(L,"floor",floor_fn);
    lua_pushlstring(L,_binary_site_fnl_start,_binary_site_fnl_end-_binary_site_fnl_start);
    lua_setglobal(L,"site_source");
    if (luaL_loadbufferx(L,_binary_start_luac_start,_binary_start_luac_end-_binary_start_luac_start,
        "=guest","b") || lua_pcall(L,0,0,0)) panic(L);
    fail("session ended");
}
