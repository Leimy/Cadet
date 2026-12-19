#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/coalesce
mkdir -p "$d/proof" build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
for src in mmu/pages mux/mapping duplex/receipt inversion/dispatch coalesce/domain; do
  aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fstack-usage -fno-tree-loop-distribute-patterns \
    -Isrc -Immu -Imux -Iduplex -Iinversion -Icoalesce -gnatet="$d/target.atp" -c "$src.adb" -o "$d/${src##*/}.o"
done
aarch64-elf-gcc -DMMU_SPLIT -c mux/enable.S -o "$d/enable.o"
aarch64-elf-gcc -DMMU_SPLIT -DTIMER_TEST -c coalesce/entry.S -o "$d/entry.o"
set -- --target=aarch64-none-elf -mgeneral-regs-only -O2 -ffreestanding -fno-stack-protector \
  -fno-unwind-tables -fno-asynchronous-unwind-tables -fno-jump-tables -Wall -Wextra -Werror -fstack-usage
for src in scheduler actors compiler; do
  case $src in
    compiler) clang++ "$@" -std=c++20 -fno-rtti -fno-exceptions -c "coalesce/$src.cc" -o "$d/$src.o" ;;
    *) clang "$@" -std=c17 -c "coalesce/$src.c" -o "$d/$src.o" ;;
  esac
  aarch64-elf-objcopy --rename-section .text=.text.user "$d/$src.o" "$d/$src-user.o"
done
for name in merge during after open help race late wake solo; do
  case $name in
    merge) mode=1 ;;
    during) mode=2 ;;
    after) mode=3 ;;
    open) mode=4 ;;
    help) mode=5 ;;
    race) mode=6 ;;
    late) mode=7 ;;
    wake) mode=8 ;;
    solo) mode=9 ;;
  esac
  aarch64-elf-gcc -DMODE=$mode -c coalesce/stubs.S -o "$d/$name-user.o"
  aarch64-elf-ld -z max-page-size=4096 -T mux/map.ld --gc-sections -Map="$d/$name.map" \
    "$d/entry.o" "$d/enable.o" "$d/$name-user.o" "$d/scheduler-user.o" \
    "$d/actors-user.o" "$d/compiler-user.o" "$d/pages.o" "$d/mapping.o" \
    "$d/receipt.o" "$d/dispatch.o" "$d/domain.o" -o "$d/$name.elf"
  aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
  aarch64-elf-objdump -d "$d/$name.elf" > "$d/$name.dis"
done
