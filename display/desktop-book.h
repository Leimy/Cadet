#pragma once
#include <stdint.h>
#define DESK_SELECTOR 0x4341444554424f4bULL
// 0..5 use storage/affine.inc. Only the EL0 issuer supplies active,
// frequency and the last three operations.
enum { D_FUND=6, D_BALANCE, D_RECEIPT, D_RECONCILE, D_ACCOUNTS, D_FORGET,
       D_STATS=14, D_OPEN, D_CLOSE, D_START };
typedef struct {
    uint64_t op,slot,ms,epoch,target,active,hz,boot;
    uint8_t digest[32];
    char sponsor[41],ref[41],actor[41];
    uint8_t entropy[16],padding[21];
} DeskRequest;
typedef struct {
    uint64_t status,id,epoch;
    char ticket[40],text[320];
} DeskReply;
_Static_assert(sizeof(DeskRequest)==256 && sizeof(DeskReply)==384,"book protocol");
