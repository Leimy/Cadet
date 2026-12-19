// Five EL0 domains in the order used by Transport.Actor and the linker.
#define ROLE0 client_a
#define ROLE1 client_b
#define ROLE2 mux
#define ROLE3 supervisor
#define ROLE4 job
#define SPIN1 recovery_busy
#define SPIN2 cleanup_busy
#define DISPATCH transport_dispatch
.macro start_probe
    adr x2, job
    adr x3, job_top
    bl transport_start
.endm
#include "../five.inc"
