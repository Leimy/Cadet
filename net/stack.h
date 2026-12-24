#pragma once
#include "../kernel/smp.h"
// Virtual addresses are local to each actor. The lower-facing and
// upper-facing interfaces each consist of one input and one output page.
#define BELOW_IN  0x400b0000UL
#define BELOW_OUT 0x400b1000UL
#define ABOVE_OUT 0x400b2000UL
#define ABOVE_IN  0x400b3000UL
#define NIC_POOL  0x400b4000UL
#define NIC_BAR   0x400c0000UL
#define LINK_UP   0x400c4000UL
#define LINK_STOP 0x400c5000UL
#define MEMBERS   4
#define STACK_HELLO 0x43414445544e08UL
#define STACK_READY 0x43414445544e02UL
// Standalone benchmark only. The interactive image starts with zero credit.
#define INTERFACE_MS 240UL
#define APPLICATION_MS 60UL
#define APPLICATION_SLOT 3
static inline unsigned long grant_ticks(unsigned slot,unsigned long hz) {
    return hz*(slot==APPLICATION_SLOT ? APPLICATION_MS : INTERFACE_MS/3)/1000;
}
// Benchmark controls. Zero selects the normal untimed IPI policy.
#define IPI_TIMED 1
#define REPL_STACK (~0UL)
#define STACK_SLOT(i) (LIVE_SLOTS+(i))
#define STOP_STACK 1
#define SAMPLE_STACK 2
// The client issuer and driver reuse their existing directional pages.
// seq publishes a command. frames publishes a validated reply.
#define DISPLAY_PAYLOAD (2048-4*sizeof(unsigned long))
#define DISPLAY_RESTART (1UL<<23)
#define DISPLAY_LINKS 0x400c6000UL
#define DISPLAY_RETIRE (1UL<<21)
#define CLIENT_READ (~0UL)
#define CLIENT_UPPER (1UL<<16)
#define CLIENT_SPACE (2UL<<16)
#define CLIENT_PORT (3UL<<16)
#define STORE_PREFIX '@'
#define STORE_MAILBOX (4UL<<16)
typedef struct {
    unsigned long seq,command;
    unsigned char bytes[1472];
} RequestPage;
typedef struct {
    unsigned long up,frames,received,len;
#ifdef DISPLAY_GUEST
    unsigned char bytes[DISPLAY_PAYLOAD]; // second half holds a Space snapshot
#else
    unsigned char bytes[1472];
#endif
} ReplyPage;
_Static_assert(sizeof(RequestPage)<=4096 && sizeof(ReplyPage)<=4096,"control pages");
typedef struct {
    unsigned long at,interrupts,left[MEMBERS];
    unsigned long serial,timed,serial_quiet,nic_quiet,frames,received;
    unsigned long ipi[MAX_CPUS];
} Sample;
// On the UART only the online counters follow the fixed fields.
#define SAMPLE_BYTES(n) (sizeof(Sample)-(MAX_CPUS-(n))*sizeof(unsigned long))

typedef struct {
    unsigned long slot,ms;
    char sponsor[41],ref[41];
} Refuel;
typedef struct {
    unsigned long id,ticks;
    char sponsor[41],ref[41];
} Funding;
enum { FUNDED=1, NO_FUNDS, STILL_FUNDED, DUPLICATE, CONFLICT };
typedef struct {
    Sample sample;
    unsigned long boot,pid,frequency,pending,status,attempt,blocked;
    Funding grants[MEMBERS];
} NetworkReport;
#define BLOCKED (~0UL)
#define NO_PACKET (~1UL)
