#!/bin/sh
# Run after mac/build.sh. Separate directory, disposable devices, no NIC.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/vz
t=$PWD/$d/ipc
mkdir -p "$t"
aarch64-elf-gcc --RTS=build/rts -gnat2022 -g -mgeneral-regs-only -Os -fno-pie \
    -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
    -Imac/board -Immu -Ikernel/initial -Idisplay/initial -Inet -Inet/initial \
    -c mac/board/ipc_trial.adb -o "$t/ipc_trial.o"
(cd "$d" && aarch64-elf-ld -z max-page-size=4096 --gc-sections -T actor.ld \
    --defsym=_ada_start=_ada_ipc_trial board.o network_start.o services.o mmio.o vsock.o \
    "$t/ipc_trial.o" words.o grants.o memory.o -o "$t/trial.elf")
aarch64-elf-objcopy -O binary "$t/trial.elf" "$t/trial.bin"
# Permit 1 and 2 only in this test launcher. Production keeps its minimum.
sed 's/c.CPUCount<4/c.CPUCount<1/' mac/machine.m > "$t/machine.m"
cc -O2 -Wall -Werror -fobjc-arc -Imac -framework Foundation -framework Virtualization \
    "$t/machine.m" -o "$t/machine"
codesign --force --sign - --entitlements mac/virtualization.plist "$t/machine"
for disk in a b; do dd if=/dev/zero of="$t/$disk.raw" bs=1m count=1 2>/dev/null; done
./fnl mac/ipc-variants.fnl
