#define ROLE0 client
#define ROLE1 mux
#define ROLE2 compiler
#define ROLE3 patron
#define ROLE4 agent
#define SPIN1 work
#define SPIN2 loop_test
#define DISPATCH delivery_dispatch
.macro start_probe
    mrs x4, cntkctl_el1
    orr x4, x4, #2
    msr cntkctl_el1, x4
    isb
    bl delivery_start
.endm
#include "../five.inc"
