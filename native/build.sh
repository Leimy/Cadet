#!/bin/sh
# Build the loader guest and linkable SDK. No actor object goes into the guest.
set -eu
cd "$(dirname "$0")/.."
if [ "${1:-}" = --initial ]; then exec sh native/initial/build.sh; fi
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

set -- -mno-outline-atomics -Os -ffreestanding -fno-stack-protector -fno-pie -fno-unwind-tables \
    -fno-asynchronous-unwind-tables -mgeneral-regs-only -fno-jump-tables \
    -Wall -Wextra -Werror -Inative -Icoalesce -Iformula
for name in fixture race outage storage; do
    obj=$d/$name
    mkdir -p "$obj"
    flags=
    deps=
    dispatch=kernel/dispatch.c
    transport=
    entry=kernel/entry.S
    if [ "$name" = storage ]; then
        flags=-DSTORAGE
        entry=formula/entry.S
        dispatch=formula/live.c
    else
        deps=-MMD
        transport="$obj/transport.o $obj/scheduler.o"
        "$cc" "$@" -c native/transport.c -o "$obj/transport.o"
        if [ "$name" = outage ]; then entry=native/outage.S; fi
        fixture=
        if [ "$name" = race ]; then fixture=-DCLAIM_RACE; fi
        "$cc" "$@" $fixture -c native/scheduler.c -o "$obj/scheduler.o"
    fi
    "$cc" -DPOLICY_VM -DNATIVE -DTIMER_TEST -c "$entry" -o "$obj/entry.o"
    "$cc" "$@" $flags $deps -c kernel/native-pages.c -o "$obj/service.o"
    "$cc" "$@" -DNATIVE $flags $deps -c "$dispatch" -o "$obj/dispatch.o"
    "$cc" "$@" $flags -c native/loader.c -o "$obj/loader.o"
    aarch64-elf-ld -z max-page-size=4096 -T policy/map.ld --gc-sections -Map="$d/$name.map" \
        "$obj/entry.o" "$d/enable.o" "$d/pages.o" "$d/mapping.o" "$obj/service.o" \
        "$obj/loader.o" $transport "$obj/dispatch.o" "$d/credit.o" "$d/fuel.o" -o "$d/$name.elf"
    aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
done
sh kernel/check-layout.sh "$d/fixture"
# Only EL0 changes to synchronize contenders. Check the linked privileged bytes.
for name in fixture race; do
    aarch64-elf-objcopy -j .kernel -O binary "$d/$name.elf" "$d/$name/kernel.bin"
done
cmp "$d/fixture/kernel.bin" "$d/race/kernel.bin"
"$cc" "$@" -c native/crt0.c -o "$d/crt0.o"
"$cc" "$@" -c native/runtime.c -o "$d/runtime.o"
"$cc" "$@" -c native/ada.c -o "$d/ada.o"
"$cc" -c native/ports.S -o "$d/ports.o"
"$cc" -c native/memory.S -o "$d/memory.o"
aarch64-elf-ar rcs "$d/libcadet.a" "$d/runtime.o" "$d/ada.o" "$d/ports.o" "$d/memory.o"
"$cc" -E -P native/actor.ld.S -o "$d/actor.ld"
./native/link.sh "$d/clerk.elf" native/clerk.c
./native/link.sh "$d/router.elf" native/router.c
./native/link.sh "$d/long.elf" native/clerk.c -DWORK_MS=190
./native/link.sh "$d/stranded.elf" native/stranded.c
./native/link.sh "$d/short.elf" native/clerk.c -DWORK_MS=40
./native/link.sh "$d/forward.elf" native/choose.c
./native/link.sh "$d/reverse.elf" native/choose.c -DSTEP=-1 -DTURN_MS=15
./native/link.sh "$d/stall.elf" native/choose.c -DSTALL_AFTER=0
./native/link.sh "$d/visible.elf" native/choose.c -DTHINK_MS=4
./native/link.sh "$d/late.elf" native/choose.c -DSTALL_AFTER=16
./net/stack-build.sh --link
echo "Built $d/guest.img, storage.img, crt0.o, libcadet.a, clerk.elf, router.elf and timing and scheduler examples"
