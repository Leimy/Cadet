#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/duplex
mkdir -p "$d/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
for src in mmu/pages mux/mapping duplex/receipt duplex/duplex; do
  aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fstack-usage -fno-tree-loop-distribute-patterns \
    -Isrc -Immu -Imux -Ibudget -Iduplex -gnatet="$d/target.atp" -c "$src.adb" -o "$d/${src##*/}.o"
done
aarch64-elf-gcc -DMMU_SPLIT -c mux/enable.S -o "$d/enable.o"
aarch64-elf-gcc -DMMU_SPLIT -DTIMER_TEST -c duplex/entry.S -o "$d/entry.o"
for name in trace stress; do
  case $name in
    trace) rounds=8 ;;
    stress) rounds=4096 ;;
  esac
  aarch64-elf-gcc -DROUNDS="$rounds" -c duplex/user.S -o "$d/$name-user.o"
  aarch64-elf-ld -z max-page-size=4096 -T mux/map.ld --gc-sections -Map="$d/$name.map" \
    "$d/entry.o" "$d/enable.o" "$d/$name-user.o" "$d/pages.o" "$d/mapping.o" \
    "$d/receipt.o" "$d/duplex.o" -o "$d/$name.elf"
  aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
  aarch64-elf-objdump -d "$d/$name.elf" > "$d/$name.dis"
done
