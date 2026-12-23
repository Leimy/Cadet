#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/net
mkdir -p "$d/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
cc=aarch64-elf-gcc
"$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
    -Immu -Inet -gnatet="$d/target.atp" -c net/lease.adb -o "$d/lease.o"
"$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
    -Inet -c net/datagrams.adb -o "$d/datagrams.o"
"$cc" -c net/entry.S -o "$d/entry.o"
set -- -std=gnu17 -O2 -Wall -Wextra -Werror -fno-pie -ffreestanding -mgeneral-regs-only \
    -fno-tree-loop-distribute-patterns -fno-stack-protector -fno-asynchronous-unwind-tables -fstack-usage
for unit in port; do
    "$cc" "$@" -c "net/$unit.c" -o "$d/$unit.o"
done
for mode in echo yield fence tamper; do
    "$cc" "$@" -D"$mode" -c net/packet.c -o "$d/packet.o"
    "$cc" "$@" -D"$mode" -c net/driver.c -o "$d/driver.o"
    aarch64-elf-ld -z max-page-size=4096 -T net/map.ld --gc-sections -Map="$d/$mode.map" \
        "$d/entry.o" "$d/port.o" "$d/lease.o" "$d/driver.o" "$d/packet.o" -o "$d/$mode.elf"
    aarch64-elf-objcopy -O binary "$d/$mode.elf" "$d/$mode.img"
    aarch64-elf-objdump -d "$d/$mode.elf" >"$d/$mode.dis"
done
cc -std=c17 -Wall -Wextra -Werror -O2 net/peer.c -o "$d/peer"
