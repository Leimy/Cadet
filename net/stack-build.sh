#!/bin/sh
# Use the native dispatcher with optional boot-bound notifications. Keep
# boot-only page construction outside the three runtime kernel text pages.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
if [ "${1:-}" != --link ]; then exec ./native/build.sh; fi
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
"$cc" "$@" -c native/allowance.c -o "$d/stack/allowance.o"
"$cc" "$@" -DNATIVE -MMD -c kernel/native-pages.c -o "$d/stack/bootmap.o"
"$cc" "$@" -c net/platform.c -o "$d/stack/platform.o"
"$cc" "$@" -c native/transport.c -o "$d/stack/transport.o"
"$cc" "$@" -c net/launch.c -o "$d/stack/bootstrap.o"
aarch64-elf-ld -z max-page-size=4096 --defsym=board_end=0x40670000 -T policy/map.ld --gc-sections \
    --wrap=map_policy -Map="$d/stack.map" \
    "$d/stack/entry.o" "$n/enable.o" "$n/pages.o" "$n/mapping.o" "$d/stack/bootmap.o" \
    "$n/fixture/loader.o" "$d/stack/bootstrap.o" "$d/stack/transport.o" "$d/stack/scheduler.o" \
    "$d/stack/dispatch.o" "$n/credit.o" "$n/fuel.o" "$d/stack/platform.o" "$d/lease.o" "$d/stack/allowance.o" \
    -o "$d/stack.elf"
sh kernel/check-layout.sh "$d/stack"
# The four actor implementations must arrive through the ELF loader.
if aarch64-elf-nm "$d/stack.elf" | grep -Eq ' [Tt] (actor|ip_actor|driver)$'; then
    echo "Unexpected actor in boot image" >&2
    exit 1
fi
aarch64-elf-objcopy -O binary "$d/stack.elf" "$d/stack.img"
for actor in nic ipv4 service; do
    ./native/link.sh "$d/stack/$actor.elf" "net/$actor.c"
    ./native/link.sh "$d/stack/client-$actor.elf" "net/client-$actor.c"
done
for actor in udp client-udp; do
    ./native/link.sh "$d/stack/$actor.elf" "net/$actor.c" "$d/datagrams.o"
done
./native/link.sh "$d/stack/busy.elf" net/service.c -DPAIR_WORK
# Keep the old entry points pointing to the same native image.
for suffix in img elf map; do
    ln -sf "../net/stack.$suffix" "$n/guest.$suffix"
done
echo "Built $d/stack.img and client and server actor ELFs"
