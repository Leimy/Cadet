#!/bin/sh
set -eu
cd "$(dirname "$0")"
. ./env.sh
mkdir -p build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
set -- --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fpie -ffunction-sections -fdata-sections -fstack-usage
aarch64-elf-gcc "$@" -gnatet=build/target.atp -c src/keel.adb -o build/keel.o
aarch64-elf-gcc "$@" -c src/exercise.adb -o build/exercise.o
aarch64-elf-gcc -DREPETITIONS=1 -c start.S -o build/start.o
aarch64-elf-ld -z max-page-size=4096 -T virt.ld --gc-sections -Map=build/probe.map \
  build/start.o build/keel.o build/exercise.o -o build/probe.elf
aarch64-elf-objdump -d build/probe.elf >build/probe.dis
aarch64-elf-size build/probe.elf
aarch64-elf-nm -S build/probe.elf
aarch64-elf-objcopy -O binary build/probe.elf build/probe.img
aarch64-elf-gcc -DREPETITIONS=1000000 -c start.S -o build/million.o
aarch64-elf-ld -z max-page-size=4096 -T virt.ld --gc-sections \
  build/million.o build/keel.o build/exercise.o -o build/million.elf
aarch64-elf-objcopy -O binary build/million.elf build/million.img
