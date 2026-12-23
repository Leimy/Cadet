#pragma once
// QEMU virt with GICv3 packs sixteen targets per affinity group.
// Assembly, the guest and the host share these bounds.
#define MIN_CPUS 4
#define MAX_CPUS 36
#define SMP_BASE 0x40600000
#define EL1_STACKS 0x40610000
#define DISPATCH_PA 0x40640000
#define SMP_END 0x40670000
