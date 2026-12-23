#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
if [ "$#" -eq 0 ]; then
    ./native/build.sh
    ./net/stack-build.sh --fanout
fi
d=build/display/live
cc=aarch64-elf-gcc
compile() {
    "$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -fno-tree-loop-distribute-patterns -fstack-usage -Idisplay/live -Ispaces \
        -gnatet=build/display/target.atp -c "$1" -o "$2"
}
link() {
    extra=
    if [ "$3" = compositor ]; then extra="$d/registry.o"; fi
    ./native/link.sh "$1" "$2" $extra "$d/canvas.o" "$d/space_station.o" \
        "-Wl,--defsym=actor=_ada_$3"
    aarch64-elf-size "$1"
}
if [ "${1:-}" = --program ]; then
    # The caller supplies a private directory for this launch.
    unit=$(basename "$2" .adb)
    case "$unit" in
        [!a-z]*|*[!a-z0-9_]*|'') echo "Use a simple lowercase Ada procedure name" >&2; exit 2 ;;
    esac
    compile "$2" "$3/$unit.o"
    link "$3/actor.elf" "$3/$unit.o" "$unit"
    exit 0
fi
for unit in canvas space_station registry compositor timepiece particles; do
    compile "display/live/$unit.adb" "$d/$unit.o"
done
for actor in display clock simulation; do
    case "$actor" in
        display) unit=compositor ;;
        clock) unit=timepiece ;;
        simulation) unit=particles ;;
    esac
    link "$d/$actor.elf" "$d/$unit.o" "$unit"
done
