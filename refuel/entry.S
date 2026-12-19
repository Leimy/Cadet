#define ROLE0 parent
#define ROLE1 patron
#define ROLE2 rival
#define ROLE3 outsider
#define ROLE4 child
#define SPIN1 work
#define SPIN2 check_time
#define DISPATCH refuel_dispatch
.macro start_probe
    // Let the finite EL0 workload read the virtual counter.
    mrs x4, cntkctl_el1
    orr x4, x4, #2
    msr cntkctl_el1, x4
    isb
    bl refuel_start
.endm
#include "../five.inc"
