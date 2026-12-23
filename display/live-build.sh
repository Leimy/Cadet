#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
if [ "${1:-}" != --actors ]; then
    ./native/build.sh
    ./net/stack-build.sh --fanout
fi
d=build/display/live
cc=aarch64-elf-gcc
"$cc" -c display/live/ports.S -o "$d/ports.o"
for unit in canvas compositor timepiece particles; do
    "$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -fno-tree-loop-distribute-patterns -fstack-usage -Idisplay/live \
        -gnatet=build/display/target.atp -c "display/live/$unit.adb" -o "$d/$unit.o"
done
for actor in display clock simulation; do
    case "$actor" in
        display) unit=compositor ;;
        clock) unit=timepiece ;;
        simulation) unit=particles ;;
    esac
    ./native/link.sh "$d/$actor.elf" "$d/$unit.o" "$d/canvas.o" "$d/ports.o" \
        "-Wl,--defsym=actor=_ada_$unit"
    aarch64-elf-size "$d/$actor.elf"
done
