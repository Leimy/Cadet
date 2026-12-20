#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/formula
p=build/policy
src=build/lua/lua-5.4.8/src
mkdir -p "$d"
./policy/build.sh
./spaces/repl.sh --fresh formula/export.fnl
"$src/lua" "$p/fennel" --compile "$d/total.fnl" > "$d/total.lua"
"$src/luac" -s -o "$d/total.luac" "$d/total.lua"
cc=aarch64-elf-gcc
for unit in budget/credit kernel/fuel; do
    obj=${unit##*/}
    "$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
        -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
        -Isrc -Ibudget -Ikernel -c "$unit.adb" -o "$d/$obj.o"
done
"$cc" -DPOLICY_VM -DTIMER_TEST -c formula/entry.S -o "$d/entry.o"
"$cc" '-DFENNEL_CHUNK="build/formula/total.luac"' -c policy/chunks.S -o "$d/chunks.o"
set -- -O2 -ffreestanding -fno-stack-protector -fno-pie -fno-unwind-tables \
    -fno-asynchronous-unwind-tables -ffunction-sections -fdata-sections \
    -Wall -Wextra -Werror -I"$src" -Icoalesce -Iformula -Ipolicy -I"$d"
"$cc" "$@" -c formula/worker.c -o "$d/worker.o"
"$cc" "$@" -c formula/live-worker.c -o "$d/live-worker.o"
set -- "$@" -mgeneral-regs-only -fno-jump-tables
"$cc" "$@" -c formula/dispatch.c -o "$d/dispatch.o"
if aarch64-elf-nm -u "$d/fuel.o" "$d/credit.o" "$d/dispatch.o" | grep -E ' (memset|memcpy)$'; then
    echo "Kernel code must not call the user-mode C library" >&2
    exit 1
fi
for name in resume stale live storage; do
    reprice=0
    worker=worker
    if [ "$name" = stale ]; then reprice=1; fi
    if [ "$name" = storage ]; then
        worker=live-worker
        "$cc" "$@" -DSTORAGE -c formula/live.c -o "$d/dispatch.o"
        "$cc" "$@" -Iformula -c storage/actors.c -o "$d/supervisor.o"
    elif [ "$name" = live ]; then
        worker=live-worker
        "$cc" "$@" -c formula/live.c -o "$d/dispatch.o"
        "$cc" "$@" -c formula/live-actors.c -o "$d/supervisor.o"
    else
        "$cc" "$@" -DREPRICE=$reprice -c formula/actors.c -o "$d/supervisor.o"
    fi
    "$cc" -nostdlib -Wl,-z,max-page-size=4096 -T policy/map.ld -Wl,--gc-sections,-Map="$d/$name.map" \
        "$d/entry.o" "$p/enable.o" "$d/supervisor.o" "$d/dispatch.o" "$d/credit.o" "$d/fuel.o" \
        build/coalesce/pages.o build/coalesce/mapping.o "$p/service.o" "$d/$worker.o" "$d/chunks.o" \
        "$p"/core/*.o -Wl,--start-group -lc -lm -lgcc -Wl,--end-group -o "$d/$name.elf"
    aarch64-elf-objcopy -O binary "$d/$name.elf" "$d/$name.img"
    aarch64-elf-objdump -d "$d/$name.elf" > "$d/$name.dis"
done
