#pragma once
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
#define STACK_HELLO 0x43414445544e01UL
#define STACK_READY 0x43414445544e02UL
#define STACK_GRANT_MS 250
