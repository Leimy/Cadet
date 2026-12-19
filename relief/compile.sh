#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
mkdir -p build/relief/proof
aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
    -Immu -Ipolicy -Irelief -gnatet=build/relief/target.atp -c relief/claims.adb -o build/relief/claims.o
