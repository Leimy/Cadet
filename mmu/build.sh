#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./ipc/build.sh >/dev/null
out=build/mmu
mkdir -p "$out/proof"
aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fpie \
  -ffunction-sections -fdata-sections -fstack-usage -gnatet="$out/target.atp" \
  -c mmu/pages.adb -o "$out/pages.o"
for mode in off shared split; do
  dir=$out/$mode
  mkdir -p "$dir"
  case $mode in
    off) set -- ;;
    shared) set -- -DMMU_ON ;;
    split) set -- -DMMU_ON -DMMU_SPLIT ;;
  esac
  aarch64-elf-gcc "$@" -c ipc/entry.S -o "$dir/entry.o"
  aarch64-elf-gcc "$@" -c mmu/enable.S -o "$dir/enable.o"
  for name in probe million; do
    aarch64-elf-ld -z max-page-size=4096 -T mmu/map.ld --gc-sections -Map="$dir/$name.map" \
      "$dir/entry.o" "$dir/enable.o" "build/ipc/$name-user.o" "$out/pages.o" \
      build/ipc/rendezvous.o build/ipc/keel-in_place.o -o "$dir/$name.elf"
    aarch64-elf-objcopy -O binary "$dir/$name.elf" "$dir/$name.img"
  done
  aarch64-elf-objdump -d "$dir/probe.elf" > "$dir/probe.dis"
  aarch64-elf-size "$dir/probe.elf"
done
