#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/recovery
mkdir -p "$d/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
for src in mmu/pages mux/mapping recovery/policy recovery/transport; do
  aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fstack-usage -fno-tree-loop-distribute-patterns \
    -Isrc -Immu -Imux -Irecovery -gnatet="$d/target.atp" -c "$src.adb" -o "$d/${src##*/}.o"
done
aarch64-elf-gcc -DMMU_SPLIT -c mux/enable.S -o "$d/enable.o"
aarch64-elf-gcc -DTIMER_TEST -c recovery/entry.S -o "$d/entry.o"
for name in pooled split stuck hold; do
  case $name in
    pooled) mode=-DPOOLED ;;
    split) mode=-DPARTITIONED ;;
    stuck) mode=-DSTUCK ;;
    hold) mode=-DHOLD ;;
  esac
  aarch64-elf-gcc "$mode" -c recovery/user.S -o "$d/$name-user.o"
  aarch64-elf-ld -z max-page-size=4096 -T recovery/map.ld --gc-sections -Map="$d/$name.map" \
    "$d/entry.o" "$d/enable.o" "$d/$name-user.o" "$d/pages.o" "$d/mapping.o" \
    "$d/transport.o" "$d/policy.o" -o "$d/$name.elf"
  aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
  aarch64-elf-objcopy -O binary --only-section=.kernel "$d/$name.elf" "$d/$name.kernel"
  aarch64-elf-objdump -d "$d/$name.elf" > "$d/$name.dis"
done
cmp "$d/pooled.kernel" "$d/split.kernel"
cmp "$d/split.kernel" "$d/stuck.kernel"
cmp "$d/split.kernel" "$d/hold.kernel"
