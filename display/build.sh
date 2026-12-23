#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./mmu/build.sh >/dev/null
d=build/display
mkdir -p "$d/proof"
cc=aarch64-elf-gcc
for unit in board virtio surface scene; do
    "$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fpie \
        -ffunction-sections -fdata-sections -fstack-usage -Immu -Idisplay \
        -gnatet="$d/target.atp" -c "display/$unit.adb" -o "$d/$unit.o"
done
"$cc" -c display/entrypoint.S -o "$d/entrypoint.o"
"$cc" -c display/client.S -o "$d/client.o"
aarch64-elf-ld -z max-page-size=4096 -T display/map.ld --gc-sections --wrap=build_pages \
    -Map="$d/vz.map" build/mmu/split/entry.o build/mmu/split/enable.o \
    build/mmu/pages.o build/ipc/rendezvous.o build/ipc/keel-in_place.o \
    "$d/board.o" "$d/entrypoint.o" "$d/virtio.o" "$d/surface.o" -o "$d/vz.elf"
# Fail the build if either user-space unit leaks into a privileged section.
awk '
/^\./ { section=$1 }
$NF ~ /\/(virtio|surface)[.]o$/ && $1 != "LOAD" && section != "" && section!=".comment" {
    if (section!=".service") { print "Unexpected device code in",section; exit 1 }
    found[$NF]=1
}
END { if (length(found)!=2) exit 1 }
' "$d/vz.map"
aarch64-elf-objcopy -O binary "$d/vz.elf" "$d/vz.img"
aarch64-elf-ld -z max-page-size=4096 -T display/painter.ld --gc-sections \
    "$d/client.o" "$d/scene.o" -o "$d/scene.elf"
aarch64-elf-size "$d/vz.elf" "$d/scene.elf"
