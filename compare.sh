#!/bin/sh
# Leave the function, its callers and the default image unchanged.
set -eu
cd "$(dirname "$0")"
. ./env.sh
verify=${1:-}
./build.sh
out=build/inout
mkdir -p "$out"
cp src/keel.ads src/keel.adb "$out/"
# Both images exercise the same scenarios. Change only the call syntax.
{
  echo 'with Keel.In_Place;'
  sed 's/S := Step (/Keel.In_Place.Step (/' src/exercise.adb
} > "$out/exercise.adb"
set -- --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fpie -ffunction-sections -fdata-sections -fstack-usage
aarch64-elf-gcc "$@" -I"$out" -c inout/keel-in_place.adb -o "$out/keel-in_place.o"
aarch64-elf-gcc "$@" -Iinout -c "$out/exercise.adb" -o "$out/exercise.o"
for name in probe million; do
  case $name in
    probe) entry=build/start.o ;;
    million) entry=build/million.o ;;
  esac
  aarch64-elf-ld -z max-page-size=4096 -T virt.ld --gc-sections \
    "$entry" "$out/keel-in_place.o" "$out/exercise.o" -o "$out/$name.elf"
  aarch64-elf-objcopy -O binary "$out/$name.elf" "$out/$name.img"
done
aarch64-elf-objdump -d "$out/probe.elf" > "$out/probe.dis"
aarch64-elf-size "$out/probe.elf"
aarch64-elf-nm -S "$out/probe.elf"
if [ "$verify" = --prove ]; then
  gnatprove -Pinout.gpr -j2 --mode=all --checks-as-errors=on --report=all --level=2 -U
fi
# Use a longer run for timing so VM launch jitter matters less.
aarch64-elf-gcc -DREPETITIONS=10000000 -c start.S -o "$out/long.o"
for variant in value inout; do
  case $variant in
    value) objects="build/keel.o build/exercise.o" ;;
    inout) objects="$out/keel-in_place.o $out/exercise.o" ;;
  esac
  aarch64-elf-ld -z max-page-size=4096 -T virt.ld --gc-sections \
    "$out/long.o" $objects -o "$out/$variant.elf"
  aarch64-elf-objcopy -O binary "$out/$variant.elf" "$out/$variant.img"
done
