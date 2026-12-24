#!/bin/sh
# Linkable EL0 runtime only. No board or kernel objects.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/native
mkdir -p "$d"
cc=aarch64-elf-gcc
set -- -mno-outline-atomics -Os -ffreestanding -fno-stack-protector -fno-pie -fno-unwind-tables \
    -fno-asynchronous-unwind-tables -mgeneral-regs-only -fno-jump-tables \
    -Wall -Wextra -Werror -Inative -Icoalesce -Iformula
"$cc" "$@" -c native/crt0.c -o "$d/crt0.o"
"$cc" "$@" -c native/runtime.c -o "$d/runtime.o"
"$cc" "$@" -c native/ada.c -o "$d/ada.o"
"$cc" -c native/ports.S -o "$d/ports.o"
"$cc" -c native/memory.S -o "$d/memory.o"
aarch64-elf-ar rcs "$d/libcadet.a" "$d/runtime.o" "$d/ada.o" "$d/ports.o" "$d/memory.o"
"$cc" -E -P native/actor.ld.S -o "$d/actor.ld"
