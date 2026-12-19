#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/budget
mkdir -p "$d/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
for src in mmu/pages mux/mapping budget/credit budget/schedule; do
  aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fstack-usage -fno-tree-loop-distribute-patterns \
    -Isrc -Immu -Imux -Ibudget -gnatet="$d/target.atp" -c "$src.adb" -o "$d/${src##*/}.o"
done
aarch64-elf-gcc -DMMU_SPLIT -c mux/enable.S -o "$d/enable.o"
aarch64-elf-gcc -DTIMER_TEST -c budget/entry.S -o "$d/entry.o"
for name in direct nested resume exhausted leaf armed; do
  case $name in
    direct) mode=0 ;;
    nested) mode=1 ;;
    resume) mode=2 ;;
    exhausted) mode=3 ;;
    leaf) mode=4 ;;
    armed) mode=5 ;;
  esac
  aarch64-elf-gcc -DTEST="$mode" -c budget/user.S -o "$d/$name-user.o"
  aarch64-elf-ld -z max-page-size=4096 -T budget/map.ld --gc-sections -Map="$d/$name.map" \
    "$d/entry.o" "$d/enable.o" "$d/$name-user.o" "$d/pages.o" "$d/mapping.o" \
    "$d/schedule.o" "$d/credit.o" -o "$d/$name.elf"
  aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
  aarch64-elf-objdump -d "$d/$name.elf" > "$d/$name.dis"
done
