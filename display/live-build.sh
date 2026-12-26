#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
rts=build/rts
if [ "${1:-}" = --space ] && [ "${CADET_VZ:-}" = 1 ]; then
    if [ ! -f "$KEEL_TOOLS/ready" ]; then
        ./tools.sh --compiler >"$3/install.log" 2>&1 || { tail -10 "$3/install.log" >&2; exit 1; }
        mkdir -p "$KEEL_TOOLS/rts/adainclude" "$KEEL_TOOLS/rts/adalib"
        cp "$KEEL_TOOLS/system.ads" "$KEEL_TOOLS/rts/adainclude/"
        touch "$KEEL_TOOLS/ready"
    fi
    rts="$KEEL_TOOLS/rts"
elif [ "${1:-}" = --space ] && [ "${CADET_BUNDLE:-}" = 1 ]; then
    python3 -B release/compiler.py
    rts="$KEEL_TOOLS/rts"
fi
. ./env.sh
if [ "$#" -eq 0 ]; then
    ./policy/host.sh
    ./storage/host.sh
    ./display/initial/build.sh
fi
d=build/display/live
target=build/display/target.atp
cc=aarch64-elf-gcc
compile() {
    "$cc" --RTS="$rts" -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -fno-tree-loop-distribute-patterns -fstack-usage -I"$(dirname "$1")" -Idisplay/live -Ispaces \
        "-gnatet=$target" -c "$1" -o "$2"
}
link() {
    extra=
    if [ "$3" = compositor ]; then extra="$d/registry.o"; fi
    ./native/link.sh "$1" "$2" $extra "$d/canvas.o" "$d/space_station.o" \
        "-Wl,--defsym=actor=_ada_$3"
    aarch64-elf-size "$1"
}
if [ "${1:-}" = --space ]; then
    # The hosted adapter sends pinned objects. Keep the GNAT unit names
    # in a private directory, so an earlier spec cannot enter a later build.
    unit=$2
    case "$unit" in
        [!a-z]*|*[!a-z0-9_]*|'') echo "Invalid Ada unit name" >&2; exit 2 ;;
    esac
    stage=$(mktemp -d "$3/job-XXXXXX")
    target="$stage/target.atp"
    trap 'rm -rf "$stage"' EXIT
    cp "$4" "$stage/$unit.adb"
    if [ "$#" -eq 5 ]; then cp "$5" "$stage/$unit.ads"; fi
    compile "$stage/$unit.adb" "$stage/$unit.o"
    link "$3/actor.elf" "$stage/$unit.o" "$unit"
    exit 0
fi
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
    cp "display/live/$unit.adb" "$d/$actor.source"
done
