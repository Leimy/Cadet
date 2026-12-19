#include "cadet.h"
// Test instrumentation, separate from the candidate ABI.
enum { MERGE = 1, DURING = 2, AFTER = 3, OPEN = 4 };
word scenario(void);
word configure(word mode);
word gate_open(void);
word release_waiter(void);
word poll(void);
_Noreturn void finish(void);
_Noreturn void fail(void);
