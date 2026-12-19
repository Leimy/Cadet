#include "test.h"

void client(word id) {
    if (id != 1) while (!gate_open()) {}
    pair result = call(17 + id, 1, 1 + id);
    if (id == 1) {
        const word n = 1UL << 24;
        if (result.tag || result.value != 18 + n * (n + 1) / 2) fail();
    } else if (result.tag != 1 || result.value) fail();
    finish();
}

void spare(void) {
    if (withdraw_call(4, 1) || withdraw_call(5, 2)) fail();
    for (;;) {
        // Keep the other cores doing EL0 work between observations.
        volatile word sum = 0;
        for (word i = 1; i <= 512; i++) sum = sum + i;
        if (sum != 512UL * 513 / 2) fail();
        if (!poll()) continue;
        if (!withdraw_call(5, 1) || withdraw_call(5, 1)) fail();
    }
}

void other(void) {
    volatile word sum = 0;
    for (word i = 1; i <= 4096; i++) sum = sum + i;
    if (sum != 4096UL * 4097 / 2) fail();
    reply_receive(sum, 0);
    fail();
}
