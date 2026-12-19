#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
out=build/mux
mkdir -p "$out/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
for src in mmu/pages mux/mapping mux/accounts mux/session; do
  aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fstack-usage -fno-tree-loop-distribute-patterns \
    -Isrc -Immu -Imux -gnatet="$out/target.atp" -c "$src.adb" -o "$out/${src##*/}.o"
done
for mode in shared split; do
  d=$out/$mode
  mkdir -p "$d"
  set --
  if [ "$mode" = split ]; then set -- -DMMU_SPLIT; fi
  aarch64-elf-gcc "$@" -c mux/enable.S -o "$d/enable.o"
  aarch64-elf-gcc "$@" -DTIMER_TEST -c mux/entry.S -o "$d/entry.o"
  for name in normal cancel overrun deferred deferred-overrun; do
    case $name in
      normal) test_id=0 ;;
      cancel) test_id=1 ;;
      overrun) test_id=2 ;;
      deferred) test_id=3 ;;
      deferred-overrun) test_id=4 ;;
    esac
    aarch64-elf-gcc -DTEST=$test_id -c mux/user.S -o "$d/$name-user.o"
    aarch64-elf-ld -z max-page-size=4096 -T mux/map.ld --gc-sections -Map="$d/$name.map" \
      "$d/entry.o" "$d/enable.o" "$d/$name-user.o" "$out/pages.o" "$out/mapping.o" \
      "$out/accounts.o" "$out/session.o" -o "$d/$name.elf"
    aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
    aarch64-elf-objdump -d "$d/$name.elf" > "$d/$name.dis"
  done
done
