#!/bin/sh
# Use the native dispatcher with optional boot-bound notifications. Keep
# boot-only page construction outside the three runtime kernel text pages.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
case "${1:-}" in
    --link) fanout=no; ./net/build.sh ;;
    --fanout|--block|--extended|--grant-barrier) fanout=$1 ;;
    *) exec ./native/build.sh ;;
esac
n=build/native
d=build/net
mkdir -p "$d/stack"
cc=aarch64-elf-gcc
set -- -mno-outline-atomics -Os -ffreestanding -fno-stack-protector -fno-pie \
    -fno-unwind-tables -fno-asynchronous-unwind-tables -mgeneral-regs-only \
    -fno-jump-tables -Wall -Wextra -Werror -Inative -Icoalesce -Iformula -DKEEL_NOTIFICATIONS
link_profile() {
    dest=$1
    profile=$2
    aarch64-elf-ld -z max-page-size=4096 --defsym=board_end=0x40670000 -T policy/map.ld --gc-sections \
        --wrap=map_policy -Map="$dest.map" \
        "$d/stack/entry.o" "$n/enable.o" "$n/pages.o" "$n/mapping.o" "$d/stack/bootmap.o" \
        "$n/fixture/loader.o" "$profile/bootstrap.o" "$d/stack/transport.o" "$d/stack/scheduler.o" \
        "$d/stack/dispatch.o" "$n/credit.o" "$n/fuel.o" "$profile/platform.o" "$d/lease.o" "$d/stack/allowance.o" \
        -o "$dest.elf"
    sh kernel/check-layout.sh "$dest"
    aarch64-elf-objcopy -O binary "$dest.elf" "$dest.img"
}
if [ "$fanout" != no ]; then
    # The boot tables and dispatcher must agree on the notification layout.
    if [ kernel/notify.h -nt "$d/stack/dispatch.o" ] || [ kernel/dispatch.c -nt "$d/stack/dispatch.o" ]; then
        ./net/stack-build.sh --link
    fi
    # A separate boot manifest and EL0 launcher reuse the exact runtime kernel.
    live=build/display/live
    residents=3
    if [ "$fanout" = --fanout ]; then residents=4; set -- "$@" -DDISPLAY_GUEST; fi
    if [ "$fanout" = --block ]; then live=build/disk/board; set -- "$@" -DBLOCK_DEVICE; fi
    if [ "$fanout" = --extended ] || [ "$fanout" = --grant-barrier ]; then
        live=build/sql/board
        if [ "$fanout" = --grant-barrier ]; then
            live=build/sql/barrier
            set -- "$@" -DGRANT_BARRIER
        fi
        residents=4
        set -- "$@" -DBLOCK_DEVICE -DEXTENDED_CLIENT
    fi
    mkdir -p "$live"
    "$cc" "$@" -DFANOUT -c net/platform.c -o "$live/platform.o"
    "$cc" "$@" -DRESIDENTS="$residents" -c net/launch.c -o "$live/bootstrap.o"
    cp "$d/stack/"*.d "$live/"
    link_profile "$live" "$live"
    for image in "$live" "$d/stack"; do
        aarch64-elf-objcopy -j .kernel -O binary "$image.elf" "$image/kernel.bin"
    done
    cmp "$d/stack/kernel.bin" "$live/kernel.bin"
    exit 0
fi
"$cc" -DPOLICY_VM -DNATIVE -DTIMER_TEST -DKEEL_NOTIFICATIONS -c kernel/entry.S -o "$d/stack/entry.o"
"$cc" "$@" -DNATIVE -MMD -c kernel/dispatch.c -o "$d/stack/dispatch.o"
"$cc" "$@" -c native/scheduler.c -o "$d/stack/scheduler.o"
"$cc" "$@" -c native/allowance.c -o "$d/stack/allowance.o"
"$cc" "$@" -DNATIVE -MMD -c kernel/native-pages.c -o "$d/stack/bootmap.o"
"$cc" "$@" -c net/platform.c -o "$d/stack/platform.o"
"$cc" "$@" -c native/transport.c -o "$d/stack/transport.o"
"$cc" "$@" -c net/launch.c -o "$d/stack/bootstrap.o"
link_profile "$d/stack" "$d/stack"
# The four actor implementations must arrive through the ELF loader.
if aarch64-elf-nm "$d/stack.elf" | grep -Eq ' [Tt] (actor|ip_actor|driver)$'; then
    echo "Unexpected actor in boot image" >&2
    exit 1
fi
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
