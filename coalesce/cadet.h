// Experimental, integer-only AArch64 ABI. A pair travels in x0 and x1.
// Selectors are local to the calling role.
#ifndef CADET_H
#define CADET_H
#ifdef __cplusplus
extern "C" {
#endif
typedef unsigned long word;
typedef struct { word value, tag; } pair;
typedef struct { word dependencies, version; } snapshot;
enum { PREEMPTED = 1, FINISHED = 2, RETRY = 3 };
snapshot observe(void);
word dispatch(word job, word version, word selector);
pair call(word message, word endpoint, word funding);
pair reply_receive(word result, word ticket);
word withdraw_call(word selector, word ticket);
void yield_slice(void);
#ifdef __cplusplus
}
#endif
#endif
