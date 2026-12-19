#include "live.h"
void scheduler(void) {
    for (;;) invoke(STEP,0,0);
}
#include "client.inc"
