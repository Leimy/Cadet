#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./policy/build.sh
./relief/compile.sh
g=build/relief
d=build/policy
cc=aarch64-elf-gcc
"$cc" -DPOLICY_VM -DGUARDED -DEXTERNAL -DMMU_SPLIT -c mux/enable.S -o "$g/enable.o"
"$cc" -O2 -ffreestanding -fno-stack-protector -fno-pie -ffunction-sections -fdata-sections \
    -Wall -Wextra -Werror -mgeneral-regs-only -fno-jump-tables -Icoalesce -c relief/actors.c -o "$g/supervisor.o"
# Reuse the BOTH control. The two original supervisors must exhaust.
for name in race first-a first-b revoke-a live-a live-b; do
    stream=
    case "$name" in
        race) trial=0 ;;
        first-a|live-a) trial=1 ;;
        first-b|live-b) trial=2 ;;
        revoke-a) trial=3 ;;
    esac
    case "$name" in live-*) stream=-DSPACE_STREAM ;; esac
    "$cc" -DPOLICY_VM -DGUARDED -DEXTERNAL -DTIMER_TEST -I"$d/guard" -DTRIAL=$trial $stream \
        -c relief/entry.S -o "$g/entry.o"
    "$cc" -nostdlib -Wl,-z,max-page-size=4096 -T policy/map.ld -Wl,--gc-sections,-Map="$g/$name.map" \
        "$g/entry.o" "$g/enable.o" "$d/guard/both-user.o" "$d/veneer.o" "$g/supervisor.o" \
        build/coalesce/actors-user.o build/coalesce/compiler-user.o build/coalesce/pages.o \
        build/coalesce/mapping.o build/coalesce/receipt.o build/coalesce/dispatch.o \
        build/coalesce/domain.o "$g/claims.o" "$d/service.o" "$d/worker.o" "$d/chunks.o" "$d"/core/*.o \
        -Wl,--start-group -lc -lm -lgcc -Wl,--end-group -o "$g/$name.elf"
    aarch64-elf-objcopy -O binary "$g/$name.elf" "$g/$name.img"
done
aarch64-elf-objdump -d "$g/race.elf" > "$g/race.dis"
