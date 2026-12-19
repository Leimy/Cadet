#!/bin/sh
# Link a standalone native actor. Run from the project root.
set -eu
. ./env.sh
d=build/native
if [ "$#" -lt 2 ]; then echo "usage: $0 OUTPUT.elf SOURCE.c [CFLAGS...]" >&2; exit 2; fi
out=$1
shift
aarch64-elf-gcc -Os -ffreestanding -fno-stack-protector -fno-pie -fno-unwind-tables \
    -fno-asynchronous-unwind-tables -mgeneral-regs-only -Wall -Wextra -Werror \
    -Inative -nostdlib -Wl,-z,max-page-size=4096,--build-id=none -T "$d/actor.ld" \
    "$d/crt0.o" "$@" "$d/libcadet.a" -o "$out"
test "$(wc -c < "$out")" -le 65536 || { echo "ELF exceeds 64 KiB" >&2; exit 1; }
