#!/bin/sh
# Native entry, dispatch, ELF loader, scheduler and credit book. Only
# the board setup and the one-shot serial bootstrap differ from guest.img.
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
    -fno-jump-tables -Wall -Wextra -Werror -Inative -Icoalesce -Iformula
"$cc" "$@" -c net/platform.c -o "$d/stack/platform.o"
"$cc" "$@" -c net/launch.c -o "$d/stack/transport.o"
aarch64-elf-ld -z max-page-size=4096 --defsym=board_end=0x40416000 -T policy/map.ld --gc-sections \
    --wrap=map_policy -Map="$d/stack.map" \
    "$n/guest/entry.o" "$n/enable.o" "$n/pages.o" "$n/mapping.o" "$n/guest/service.o" \
    "$n/guest/loader.o" "$d/stack/transport.o" "$n/guest/scheduler.o" \
    "$n/guest/dispatch.o" "$n/credit.o" "$n/fuel.o" "$d/stack/platform.o" "$d/lease.o" \
    -o "$d/stack.elf"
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
