#!/bin/sh
# Build after mmu/build.sh. TEST=0 is a positive control for the shared map.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
out=build/mmu
for mode in shared split; do
  dir=$out/$mode
  if [ "$mode" = shared ]; then tests="0 1 2 3"; else tests="1 2 3 4 5"; fi
  for n in $tests; do
    name=$dir/test$n
    aarch64-elf-gcc -DTEST="$n" -c mmu/access.S -o "$name-user.o"
    set --
    if [ "$n" != 0 ]; then set -- --wrap=ipc_dispatch; fi
    aarch64-elf-ld -z max-page-size=4096 -T mmu/map.ld --gc-sections "$@" \
      "$dir/entry.o" "$dir/enable.o" "$name-user.o" "$out/pages.o" \
      build/ipc/rendezvous.o build/ipc/keel-in_place.o -o "$name.elf"
    aarch64-elf-objcopy -O binary "$name.elf" "$name.img"
  done
done
