#!/bin/sh
# Build only the comparison fixture after mac/build.sh.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/vz
aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
    -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
    -fstack-usage -Imac/board -Immu -Ikernel/initial -Idisplay/initial -Inet -Inet/initial -Ilinda \
    -c linda/ray_trial.adb -o "$d/ray_trial.o"
(cd "$d" && aarch64-elf-ld -z max-page-size=4096 --gc-sections -T actor.ld \
    --defsym=segments=0x40140000 --defsym=startup_page=0x40150000 \
    --defsym=_ada_start=_ada_ray_trial board.o network_start.o mmio.o vsock.o words.o ray_trial.o rays.o services.o memory.o -o trial.elf)
aarch64-elf-objcopy -O binary "$d/trial.elf" "$d/trial.bin"
build/lua/lua-5.4.8/src/lua mac/pack.lua --trial
cmp -n 131072 "$d/trial.img" "$d/farm.img"
