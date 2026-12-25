#!/bin/sh
# Build a trusted Scene package against the same EL0 ABI as display/build.sh.
set -eu
[ "$#" = 4 ] && [ "$1" = scene ] || { echo "Expected :unit :scene, :source and :interface" >&2; exit 1; }
: "${KEEL_TOOLS:?missing compiler cache}"
. ./env.sh
if [ ! -f "$KEEL_TOOLS/ready" ]; then
    ./tools.sh --compiler >"$2/install.log" 2>&1 || { tail -10 "$2/install.log" >&2; exit 1; }
    touch "$KEEL_TOOLS/ready"
fi
dir=$2
mkdir -p "$dir/rts/adainclude" "$dir/rts/adalib"
cp "$KEEL_TOOLS/system.ads" "$dir/rts/adainclude/"
cp "$3" "$dir/scene.adb"
cp "$4" "$dir/scene.ads"
aarch64-elf-gcc --RTS="$dir/rts" -gnat2022 -mgeneral-regs-only -Os -fpie \
    -ffunction-sections -fdata-sections -Idisplay -I"$dir" -c "$dir/scene.adb" -o "$dir/scene.o"
aarch64-elf-ld -z max-page-size=4096 -T display/painter.ld --gc-sections \
    build/display/client.o "$dir/scene.o" -o "$dir/actor.elf"
