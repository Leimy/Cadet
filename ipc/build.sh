#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
out=build/ipc
mkdir -p "$out/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
set -- --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fpie -ffunction-sections -fdata-sections -fstack-usage -Isrc -Iinout
aarch64-elf-gcc "$@" -c inout/keel-in_place.adb -o "$out/keel-in_place.o"
aarch64-elf-gcc "$@" -gnatet="$out/target.atp" -c ipc/rendezvous.adb -o "$out/rendezvous.o"
aarch64-elf-gcc -c ipc/entry.S -o "$out/entry.o"
for name in probe million; do
  count=2
  if [ "$name" = million ]; then count=1000000; fi
  aarch64-elf-gcc -DREPETITIONS="$count" -c ipc/user.S -o "$out/$name-user.o"
  aarch64-elf-ld -z max-page-size=4096 -T virt.ld --gc-sections -Map="$out/$name.map" \
    "$out/entry.o" "$out/$name-user.o" "$out/rendezvous.o" "$out/keel-in_place.o" -o "$out/$name.elf"
  aarch64-elf-objcopy -O binary "$out/$name.elf" "$out/$name.img"
done
aarch64-elf-objdump -d "$out/probe.elf" > "$out/probe.dis"
aarch64-elf-nm -nS "$out/probe.elf"
cat "$out"/*.su
