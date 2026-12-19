#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/quorum
mkdir -p "$d/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
for src in mmu/pages mux/mapping budget/credit quorum/leases quorum/quorum; do
  aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fstack-usage -fno-tree-loop-distribute-patterns \
    -Isrc -Immu -Imux -Ibudget -Iquorum -gnatet="$d/target.atp" -c "$src.adb" -o "$d/${src##*/}.o"
done
aarch64-elf-gcc -DMMU_SPLIT -c mux/enable.S -o "$d/enable.o"
aarch64-elf-gcc -DMMU_SPLIT -DTIMER_TEST -c quorum/entry.S -o "$d/entry.o"
for name in first pair three four dissent split smp; do
  target=3; votes=15; remote=0
  case $name in
    first) target=1 ;;
    pair) target=2 ;;
    four) target=4 ;;
    dissent) votes=13 ;;
    split) votes=3 ;;
    smp) remote=1 ;;
  esac
  aarch64-elf-gcc -DTARGET="$target" -DVOTES="$votes" -DREMOTE="$remote" -c quorum/user.S -o "$d/$name-user.o"
  aarch64-elf-ld -z max-page-size=4096 -T mux/map.ld --gc-sections -Map="$d/$name.map" \
    "$d/entry.o" "$d/enable.o" "$d/$name-user.o" "$d/pages.o" "$d/mapping.o" \
    "$d/credit.o" "$d/leases.o" "$d/quorum.o" -o "$d/$name.elf"
  aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
  aarch64-elf-objdump -d "$d/$name.elf" > "$d/$name.dis"
done
