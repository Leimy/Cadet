#!/bin/sh
# The desktop uses the same privileged image as the stand-alone tests.
set -eu
cd "$(dirname "$0")/../.."
. ./env.sh
./native/build.sh --initial
d=build/display/initial
k=build/native/initial
mkdir -p "$d" build/display/live
cc=aarch64-elf-gcc
for unit in images desktop; do
    "$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
        -fstack-usage -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -Immu -Idisplay/initial -c display/initial/"$unit".adb -o "$d/$unit.o"
done
"$cc" -c display/initial/ports.S -o "$d/ports.o"
"$cc" -c native/ports.S -o "$d/words.o"
aarch64-elf-ld -z max-page-size=4096 --gc-sections -T "$k/actor.ld" \
    --defsym=elf_file=0x40110000 --defsym=segments=0x40140000 --defsym=startup_page=0x40150000 \
    -Map="$d/desktop.map" "$d/ports.o" "$d/words.o" "$d/desktop.o" "$d/images.o" "$k/memory.o" \
    -o "$d/desktop.elf"
aarch64-elf-objcopy -O binary "$d/desktop.elf" "$d/desktop.bin"
cp "$k/kernel.elf" build/display/live.elf
cp "$k/kernel.map" build/display/live.map
cp "$k/kernel.bin" build/display/live/kernel.bin
sh kernel/check-layout.sh build/display/live
python3 -B display/initial/pack.py
touch build/display/live/initial.stamp
