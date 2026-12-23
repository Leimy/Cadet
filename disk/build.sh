#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
if [ "${1:-}" != --actors ]; then
    ./native/build.sh
    ./net/stack-build.sh --block
fi
d=build/disk
mkdir -p "$d/proof"
cc=aarch64-elf-gcc
"$cc" -c disk/registers.S -o "$d/registers.o"
for unit in channels virtblk driver editor journal programs volume; do
    "$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -fno-tree-loop-distribute-patterns -fstack-usage -Idisk \
        -gnatet="$d/target.atp" -c "disk/$unit.adb" -o "$d/$unit.o"
done
for actor in driver editor volume; do
    case "$actor" in
        driver) set -- "$d/virtblk.o" "$d/registers.o" ;;
        editor) set -- ;;
        volume) set -- "$d/journal.o" "$d/programs.o" ;;
    esac
    ./native/link.sh "$d/$actor.elf" "$d/$actor.o" "$d/channels.o" "$@" \
        "-Wl,--defsym=actor=_ada_$actor"
    aarch64-elf-size "$d/$actor.elf"
done
