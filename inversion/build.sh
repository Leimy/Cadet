#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/inversion
mkdir -p "$d/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
for src in mmu/pages mux/mapping duplex/receipt inversion/dispatch; do
  aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fstack-usage -fno-tree-loop-distribute-patterns \
    -Isrc -Immu -Imux -Iduplex -Iinversion -gnatet="$d/target.atp" -c "$src.adb" -o "$d/${src##*/}.o"
done
aarch64-elf-gcc -DMMU_SPLIT -c mux/enable.S -o "$d/enable.o"
aarch64-elf-gcc -DMMU_SPLIT -DTIMER_TEST -c inversion/entry.S -o "$d/entry.o"
for name in plain inherit moved low drop retain late latecut; do
  cancel=0
  case $name in
    plain)   policy=0; urgent=2 ;;
    inherit) policy=1; urgent=2 ;;
    moved)   policy=1; urgent=4 ;;
    drop)    policy=1; urgent=4; cancel=1 ;;
    retain)  policy=1; urgent=6; cancel=1 ;;
    late)    policy=1; urgent=4; cancel=2 ;;
    latecut) policy=1; urgent=6; cancel=3 ;;
    low)     policy=1; urgent=0 ;;
  esac
  aarch64-elf-gcc -DINHERIT="$policy" -DURGENT="$urgent" -DCANCEL="$cancel" -c inversion/user.S -o "$d/$name-user.o"
  aarch64-elf-ld -z max-page-size=4096 -T mux/map.ld --gc-sections -Map="$d/$name.map" \
    "$d/entry.o" "$d/enable.o" "$d/$name-user.o" "$d/pages.o" "$d/mapping.o" \
    "$d/receipt.o" "$d/dispatch.o" -o "$d/$name.elf"
  aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
  aarch64-elf-objdump -d "$d/$name.elf" > "$d/$name.dis"
done
