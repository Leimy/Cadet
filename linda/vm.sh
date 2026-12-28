#!/bin/sh
# Same general-register-only ABI and soft arithmetic as guest SQLite.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
src=build/lua/lua-5.4.8/src
libc=${1:-build/net/initial/libc.o}
out=${2:-build/linda/farm}
dir=$out/lua
mkdir -p "$dir"
"$src/lua" build/policy/fennel --compile linda/coordinator.fnl > "$out/coordinator.lua"
"$src/luac" -s -o "$out/coordinator.luac" "$out/coordinator.lua"
set -- -target aarch64-none-elf -mabi=aapcs-soft -mgeneral-regs-only -ffp-contract=off \
    -ffreestanding -fno-pie -ffunction-sections -fdata-sections -fno-stack-protector \
    -fno-asynchronous-unwind-tables -Os -std=gnu11 -fno-builtin -DNDEBUG \
    -isystem "$(dirname "$(aarch64-elf-gcc -print-file-name=libc.a)")/../include" \
    -I"$src" -Inative -include linda/vm.h
aarch64-elf-gcc --RTS=build/rts -gnat2022 -mgeneral-regs-only -Os -fno-pie \
    -ffunction-sections -fno-tree-loop-distribute-patterns -Inet -c net/paint_codec.adb -o "$dir/paint_codec.o"
objects=""
for unit in lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem lobject lopcodes lparser lstate lstring ltable ltm lundump lvm lzio; do
    obj="$dir/$unit.o"
    if [ ! -f "$obj" ] || [ "$src/$unit.c" -nt "$obj" ] || [ linda/vm.h -nt "$obj" ] || [ linda/vm.sh -nt "$obj" ]; then
        clang "$@" -c "$src/$unit.c" -o "$obj"
    fi
    objects="$objects $obj"
done
clang "$@" -Wall -Wextra -Werror -c linda/vm.c -o "$dir/vm.o"
(cd "$out" && aarch64-elf-ld -r -b binary coordinator.luac -o lua/code.o)
aarch64-elf-objcopy --rename-section .data=.rodata,alloc,load,readonly,data,contents "$dir/code.o"
aarch64-elf-ld -z max-page-size=4096 --gc-sections --defsym=station_image=1 -T sql/engine.ld \
    "$dir/vm.o" "$dir/code.o" "$dir/paint_codec.o" ${objects} "$libc" build/sql/rt-*.o build/native/libcadet.a -o "$out/policy.elf"
id=$(shasum -a 256 "$out/policy.elf" | cut -d ' ' -f1)
./native/link.sh "$out/policy-entry.elf" sql/start.S -DSTATION_SPACE "-DENGINE_ID=\"$id\""
aarch64-elf-size "$out/policy.elf"
