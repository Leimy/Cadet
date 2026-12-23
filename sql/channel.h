#pragma once
#include <stdint.h>
#include "actor.h"
#include "sqlite3.h"

// Directional pages shared only with the SPARK block actor (disk/channels.ads).
enum { IN=0x400b0000, OUT=0x400b1000, RX=IN+1280, TX=OUT+1280 };
uint64_t acquire_word(uint64_t addr);
void release_word(uint64_t addr,uint64_t value);

typedef struct {
    uint64_t reads,writes,flushes,deletes,length[2];
} Stats;
extern Stats io;
extern uint64_t epoch;
