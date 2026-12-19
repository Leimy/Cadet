#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/forkjoin
mkdir -p "$d/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
for src in mmu/pages mux/mapping budget/credit forkjoin/group_budget forkjoin/forkjoin; do
  aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fstack-usage -fno-tree-loop-distribute-patterns \
    -Isrc -Immu -Imux -Ibudget -Iforkjoin -gnatet="$d/target.atp" -c "$src.adb" -o "$d/${src##*/}.o"
done
aarch64-elf-gcc -DMMU_SPLIT -c mux/enable.S -o "$d/enable.o"
aarch64-elf-gcc -DMMU_SPLIT -DTIMER_TEST -Dmux_start=forkjoin_start -Dmux_dispatch=forkjoin_dispatch -c mux/entry.S -o "$d/entry.o"
for name in one pair three zero first half third joined late lost; do
  width=4
  done_count=0
  mode=0
  case $name in
    one) width=1 ;;
    pair) width=2 ;;
    three) width=3 ;;
    zero) ;;
    first) done_count=1 ;;
    half) done_count=2 ;;
    third) done_count=3 ;;
    joined) done_count=4 ;;
    late) done_count=2; mode=1 ;;
    lost) done_count=4; mode=2 ;;
  esac
  aarch64-elf-gcc -DWIDTH="$width" -DCOMPLETED="$done_count" -DTEST="$mode" -c forkjoin/user.S -o "$d/$name-user.o"
  aarch64-elf-ld -z max-page-size=4096 -T mux/map.ld --gc-sections -Map="$d/$name.map" \
    "$d/entry.o" "$d/enable.o" "$d/$name-user.o" "$d/pages.o" "$d/mapping.o" \
    "$d/credit.o" "$d/group_budget.o" "$d/forkjoin.o" -o "$d/$name.elf"
  aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
  aarch64-elf-objdump -d "$d/$name.elf" > "$d/$name.dis"
done
