#!/bin/sh
# Use the native dispatcher with optional boot-bound notifications. Keep
# boot-only page construction outside the three runtime kernel text pages.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./native/build.sh
./net/build.sh
n=build/native
d=build/net
mkdir -p "$d/stack"
cc=aarch64-elf-gcc
set -- -mno-outline-atomics -Os -ffreestanding -fno-stack-protector -fno-pie \
    -fno-unwind-tables -fno-asynchronous-unwind-tables -mgeneral-regs-only \
    -fno-jump-tables -Wall -Wextra -Werror -Inative -Icoalesce -Iformula -DKEEL_NOTIFICATIONS
"$cc" -DPOLICY_VM -DNATIVE -DTIMER_TEST -DKEEL_NOTIFICATIONS -c kernel/entry.S -o "$d/stack/entry.o"
"$cc" "$@" -DNATIVE -MMD -c kernel/dispatch.c -o "$d/stack/dispatch.o"
"$cc" "$@" -c native/scheduler.c -o "$d/stack/scheduler.o"
"$cc" "$@" -DNATIVE -MMD -c kernel/native-pages.c -o "$d/stack/bootmap.o"
"$cc" "$@" -c net/platform.c -o "$d/stack/platform.o"
"$cc" "$@" -c net/launch.c -o "$d/stack/transport.o"
aarch64-elf-ld -z max-page-size=4096 --defsym=board_end=0x4042a000 -T policy/map.ld --gc-sections \
    --wrap=map_policy -Map="$d/stack.map" \
    "$d/stack/entry.o" "$n/enable.o" "$n/pages.o" "$n/mapping.o" "$d/stack/bootmap.o" \
    "$n/guest/loader.o" "$d/stack/transport.o" "$d/stack/scheduler.o" \
    "$d/stack/dispatch.o" "$n/credit.o" "$n/fuel.o" "$d/stack/platform.o" "$d/lease.o" \
    -o "$d/stack.elf"
sh kernel/check-layout.sh "$d/stack"
# The four actor implementations must arrive through the ELF loader.
if aarch64-elf-nm "$d/stack.elf" | grep -Eq ' [Tt] (actor|ip_actor|driver)$'; then
    echo "Unexpected actor in boot image" >&2
    exit 1
fi
aarch64-elf-objcopy -O binary "$d/stack.elf" "$d/stack.img"
for actor in nic ipv4 udp service; do
    ./native/link.sh "$d/stack/$actor.elf" "net/$actor.c"
done
echo "Built $d/stack.img and four independent actor ELFs"
