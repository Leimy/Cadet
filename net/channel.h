#pragma once
#include "actor.h"
#include "net.h"
#include "stack.h"

// One producer and one consumer per direction. The receiver's mapping is
// read-only. Request n+2 can reuse n's slot only after consuming reply n.
// A response therefore acknowledges the matching input, even for a drop.
// CS1, a space, 32 hex digits and a space.
#define SPACE_TAG 37
enum { CAPACITY=2, MAX_FRAME=1514, DATA=1, CLOSE=2, ECHO=3, UPPER=4, DROP=5, SPACE=6 };
typedef struct { unsigned kind,len; u8 bytes[MAX_FRAME]; } Message;
typedef struct { u64 seq; Message m; } Cell;
_Static_assert(CAPACITY*sizeof(Cell)<=STRIDE,"channel exceeds one page");

static inline Cell *cell(u64 base,u64 seq) {
    return (Cell *)base+(seq-1)%CAPACITY;
}
static inline void send_msg(u64 base,u64 seq,const Message *m) {
    Cell *c=cell(base,seq);
    if (!seq || m->len>MAX_FRAME) __builtin_trap();
    c->m.kind=m->kind;
    c->m.len=m->len;
    for (unsigned i=0;i<m->len;i++) c->m.bytes[i]=m->bytes[i];
    __atomic_store_n(&c->seq,seq,__ATOMIC_RELEASE);
    cadet_signal(base==ABOVE_OUT ? 1 : 0);
}
static inline int try_msg(u64 base,u64 seq,Message *m) {
    const volatile Cell *c=cell(base,seq);
    if (__atomic_load_n(&c->seq,__ATOMIC_ACQUIRE)!=seq) return 0;
    // Parse only a private, size-checked copy. Never follow a peer pointer.
    m->kind=c->m.kind;
    m->len=c->m.len;
    if (m->len>MAX_FRAME) __builtin_trap();
    for (unsigned i=0;i<m->len;i++) m->bytes[i]=c->m.bytes[i];
    return 1;
}
static inline void receive_msg(u64 base,u64 seq,Message *m) {
    while (!try_msg(base,seq,m)) cadet_wait();
}
static inline void ask(u64 seq,Message *m) {
    send_msg(ABOVE_OUT,seq,m);
    receive_msg(ABOVE_IN,seq,m);
}
static inline void close_link(u64 seq) {
    Message end;
    end.kind=CLOSE;
    end.len=0;
    ask(seq,&end);
    if (end.kind!=CLOSE || end.len) __builtin_trap();
}
static inline void drop_msg(Message *m) {
    m->kind=DROP;
    m->len=0;
}
static inline long counts(unsigned received,unsigned sent) {
    return ((u64)received<<32)|sent;
}
