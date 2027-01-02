#!/bin/sh
# Loadable EL0 programs for the existing headless network boot.
set -eu
cd "$(dirname "$0")/../.."
. ./env.sh
d=build/net/web
mkdir -p "$d"
./native/sdk.sh
aarch64-elf-gcc -DAPPLE_VZ -c disk/registers.S -o "$d/registers.o"
for unit in channels virtblk journal programs environments; do
    aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -fstack-usage -Idisk -c "disk/$unit.adb" -o "$d/$unit.o"
done
aarch64-elf-gcc -DAPPLE_VZ -c net/initial/mmio.S -o "$d/mmio.o"
aarch64-elf-gcc -c net/web/counter.S -o "$d/counter.o"
for unit in packets channels sites nic ipv4 tcp http store block; do
    aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -fstack-usage -Idisk -Inet/web -c "net/web/web_$unit.adb" -o "$d/web_$unit.o"
done
aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
    -Inet/web -c net/web/web_connections.ads -o "$d/web_connections.o"
for unit in nic ipv4 tcp http store block; do
    set --
    if [ "$unit" = nic ]; then set -- "$d/mmio.o"; fi
    if [ "$unit" = http ]; then set -- "$d/web_sites.o"; fi
    if [ "$unit" = tcp ]; then set -- "$d/web_connections.o"; fi
    if [ "$unit" = store ]; then set -- "$d/channels.o" "$d/programs.o" "$d/environments.o" "$d/journal.o"; fi
    if [ "$unit" = block ]; then set -- "$d/virtblk.o" "$d/registers.o"; fi
    ./native/link.sh "$d/$unit.elf" "$d/web_$unit.o" "$d/web_channels.o" \
        "$d/web_packets.o" "$d/counter.o" "$@" -Wl,--defsym=actor=_ada_web_$unit
    aarch64-elf-size "$d/$unit.elf"
done
sh net/web/repl-build.sh
# IPv4-only host port forwarder. No QEMU or external network access.
cc -O2 -Wall -Werror net/web/loopback.c $(pkg-config --cflags --libs slirp) -o "$d/loopback"
