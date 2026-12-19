#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
out=build/nested
mkdir -p "$out/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
for src in mmu/pages nested/mapping nested/chain nested/handoff; do
  aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fstack-usage -fno-tree-loop-distribute-patterns \
    -Isrc -Immu -Inested -gnatet="$out/target.atp" -c "$src.adb" -o "$out/${src##*/}.o"
done
for mode in shared split; do
  d=$out/$mode
  mkdir -p "$d"
  set --
  if [ "$mode" = split ]; then set -- -DMMU_SPLIT; fi
  aarch64-elf-gcc "$@" -c nested/enable.S -o "$d/enable.o"
  aarch64-elf-gcc "$@" -c nested/entry.S -o "$d/entry.o"
  aarch64-elf-gcc "$@" -DTIMER_TEST -c nested/entry.S -o "$d/irq-entry.o"
  aarch64-elf-gcc "$@" -DTIMER_TEST -DMANUAL -c nested/entry.S -o "$d/manual-entry.o"
  for name in probe million cancel manual; do
    entry=entry
    case $name in
      probe) set -- -DREPETITIONS=2 ;;
      million) set -- -DREPETITIONS=1000000 ;;
      manual) entry=manual-entry; set -- -DTIMER_TEST -DMANUAL -DREPETITIONS=3 ;;
      cancel) entry=irq-entry; set -- -DTIMER_TEST -DREPETITIONS=3 ;;
    esac
    aarch64-elf-gcc "$@" -c nested/user.S -o "$d/$name-user.o"
    aarch64-elf-ld -z max-page-size=4096 -T nested/map.ld --gc-sections -Map="$d/$name.map" \
      "$d/$entry.o" "$d/enable.o" "$d/$name-user.o" "$out/pages.o" "$out/mapping.o" \
      "$out/chain.o" "$out/handoff.o" -o "$d/$name.elf"
    aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
    aarch64-elf-objdump -d "$d/$name.elf" > "$d/$name.dis"
  done
done
