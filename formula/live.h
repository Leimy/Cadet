#include "port.h"
// Same little-endian, 64-bit representation as Lua string.pack("<i8").
typedef struct {
    word ticket, milliseconds, units, rate, size;
    char chunk[448];
} LiveRequest;
extern LiveRequest inbox;
