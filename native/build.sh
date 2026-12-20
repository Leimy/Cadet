#!/bin/sh
# Build the loader guest and linkable SDK. No actor object goes into the guest.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
./policy/host.sh
d=build/native
mkdir -p "$d" build/storage build/rts/adainclude build/rts/adalib
cp "$KEEL_TOOLS/system.ads" build/rts/adainclude/
cc -std=c17 -Wall -Wextra -Werror -O2 storage/server.c -lsqlite3 -o build/storage/store.$$
mv build/storage/store.$$ build/storage/store
cc=aarch64-elf-gcc
for unit in mmu/pages mux/mapping budget/credit formula/fuel; do
    "$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
        -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -Isrc -Immu -Imux -Ibudget -Iformula -c "$unit.adb" -o "$d/${unit##*/}.o"
done
"$cc" -DPOLICY_VM -DMMU_SPLIT -c mux/enable.S -o "$d/enable.o"
"$cc" -DPOLICY_VM -DNATIVE -DTIMER_TEST -c formula/entry.S -o "$d/entry.o"
set -- -mno-outline-atomics -Os -ffreestanding -fno-stack-protector -fno-pie -fno-unwind-tables \
    -fno-asynchronous-unwind-tables -mgeneral-regs-only -fno-jump-tables \
    -Wall -Wextra -Werror -Inative -Icoalesce -Iformula
"$cc" "$@" -c native/service.c -o "$d/service.o"
for name in guest storage; do
    flags=
    if [ "$name" = storage ]; then flags=-DSTORAGE; fi
    "$cc" "$@" -DNATIVE $flags -c formula/live.c -o "$d/dispatch.o"
    "$cc" "$@" $flags -c native/loader.c -o "$d/loader.o"
    aarch64-elf-ld -z max-page-size=4096 -T policy/map.ld --gc-sections -Map="$d/$name.map" \
        "$d/entry.o" "$d/enable.o" "$d/pages.o" "$d/mapping.o" "$d/service.o" \
        "$d/loader.o" "$d/dispatch.o" "$d/credit.o" "$d/fuel.o" -o "$d/$name.elf"
    aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
done
"$cc" "$@" -c native/crt0.c -o "$d/crt0.o"
"$cc" "$@" -c native/runtime.c -o "$d/runtime.o"
aarch64-elf-ar rcs "$d/libcadet.a" "$d/runtime.o"
"$cc" -E -P native/actor.ld.S -o "$d/actor.ld"
./native/link.sh "$d/clerk.elf" native/clerk.c
./native/link.sh "$d/router.elf" native/router.c
echo "Built $d/guest.img, storage.img, crt0.o, libcadet.a, clerk.elf and router.elf"
