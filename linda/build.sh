#!/bin/sh
# Link a separate client ELF. The desktop and the Station use the normal kernel.
set -eu
cd "$(dirname "$0")/.."
if [ "${1:-}" != --worker-only ]; then
    ./display/live-build.sh
    ./spaces/repl.sh --build
fi
. ./env.sh
mkdir -p build/linda/proof
aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O3 -fno-pie \
    -Ilinda -c linda/tiles.adb -o build/linda/tiles.o
./native/link.sh build/linda/worker.elf net/client-service.c -DCADET_TILES build/linda/tiles.o
aarch64-elf-size build/linda/worker.elf
