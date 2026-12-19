#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/pipeline
mkdir -p "$d/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
for src in mmu/pages mux/mapping budget/credit pipeline/donation pipeline/pipeline; do
  aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fstack-usage -fno-tree-loop-distribute-patterns \
    -Isrc -Immu -Imux -Ibudget -Ipipeline -gnatet="$d/target.atp" -c "$src.adb" -o "$d/${src##*/}.o"
done
aarch64-elf-gcc -DMMU_SPLIT -c mux/enable.S -o "$d/enable.o"
aarch64-elf-gcc -DMMU_SPLIT -DTIMER_TEST -Dmux_start=pipeline_start -Dmux_dispatch=pipeline_dispatch -c mux/entry.S -o "$d/entry.o"
for name in mux compiler optimizer generator reply late empty; do
  case $name in
    mux) depth=1 ;;
    compiler) depth=2 ;;
    optimizer) depth=3 ;;
    *) depth=4 ;;
  esac
  case $name in
    reply) mode=0 ;;
    late) mode=2 ;;
    empty) mode=3 ;;
    *) mode=1 ;;
  esac
  aarch64-elf-gcc -DDEPTH="$depth" -DTEST="$mode" -c pipeline/user.S -o "$d/$name-user.o"
  aarch64-elf-ld -z max-page-size=4096 -T mux/map.ld --gc-sections -Map="$d/$name.map" \
    "$d/entry.o" "$d/enable.o" "$d/$name-user.o" "$d/pages.o" "$d/mapping.o" \
    "$d/credit.o" "$d/donation.o" "$d/pipeline.o" -o "$d/$name.elf"
  aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
  aarch64-elf-objdump -d "$d/$name.elf" > "$d/$name.dis"
done
