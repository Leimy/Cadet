#define ROLE0 client
#define ROLE1 mux
#define ROLE2 compiler
#define ROLE3 client_b
#define ROLE4 callback
#define SPIN1 work
#define SPIN2 loop_test
#define DISPATCH tail_dispatch
.macro start_probe
    bl tail_start
.endm
#include "../five.inc"
