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
for unit in mmu/pages mux/mapping budget/credit kernel/fuel; do
    "$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
        -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -Isrc -Immu -Imux -Ibudget -Ikernel -c "$unit.adb" -o "$d/${unit##*/}.o"
done
"$cc" -DPOLICY_VM -DMMU_SPLIT -c mux/enable.S -o "$d/enable.o"
"$cc" -DPOLICY_VM -DNATIVE -DTIMER_TEST -c kernel/entry.S -o "$d/entry.o"
set -- -mno-outline-atomics -Os -ffreestanding -fno-stack-protector -fno-pie -fno-unwind-tables \
    -fno-asynchronous-unwind-tables -mgeneral-regs-only -fno-jump-tables \
    -Wall -Wextra -Werror -Inative -Icoalesce -Iformula
for name in guest storage; do
    obj=$d/$name
    mkdir -p "$obj"
    flags=
    deps=
    dispatch=kernel/dispatch.c
    transport=
    if [ "$name" = storage ]; then
        flags=-DSTORAGE
        dispatch=formula/live.c
    else
        deps=-MMD
        transport="$obj/transport.o"
        "$cc" "$@" -c native/transport.c -o "$transport"
    fi
    "$cc" "$@" $flags $deps -c kernel/native-pages.c -o "$obj/service.o"
    "$cc" "$@" -DNATIVE $flags $deps -c "$dispatch" -o "$obj/dispatch.o"
    "$cc" "$@" $flags -c native/loader.c -o "$obj/loader.o"
    aarch64-elf-ld -z max-page-size=4096 -T policy/map.ld --gc-sections -Map="$d/$name.map" \
        "$d/entry.o" "$d/enable.o" "$d/pages.o" "$d/mapping.o" "$obj/service.o" \
        "$obj/loader.o" $transport "$obj/dispatch.o" "$d/credit.o" "$d/fuel.o" -o "$d/$name.elf"
    aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
done
sh kernel/check-layout.sh
"$cc" "$@" -c native/crt0.c -o "$d/crt0.o"
"$cc" "$@" -c native/runtime.c -o "$d/runtime.o"
aarch64-elf-ar rcs "$d/libcadet.a" "$d/runtime.o"
"$cc" -E -P native/actor.ld.S -o "$d/actor.ld"
./native/link.sh "$d/clerk.elf" native/clerk.c
./native/link.sh "$d/router.elf" native/router.c
echo "Built $d/guest.img, storage.img, crt0.o, libcadet.a, clerk.elf and router.elf"
