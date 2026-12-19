// Five EL0 domains in the order used by Schedule.Actor and the linker.
#define ROLE0 parent
#define ROLE1 child
#define ROLE2 grandchild
#define ROLE3 sibling
#define ROLE4 replacement
#define SPIN1 child_busy
#define SPIN2 grandchild_busy
#define DISPATCH budget_dispatch
.macro start_probe
    bl budget_start
.endm
#include "../five.inc"
