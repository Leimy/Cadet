#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
d=build/policy
src=build/lua/lua-5.4.8/src
mkdir -p "$d/core" "$d/proof"
if [ ! -x "$src/luac" ]; then ./coalesce/lua.sh; fi
if [ ! -f "$d/fennel" ]; then
    curl -fLsS https://fennel-lang.org/downloads/fennel-1.5.3 -o "$d/fennel.part"
    mv "$d/fennel.part" "$d/fennel"
fi
echo "7edd9c6b0bb055e29434e655766100609c255be021336f5bb2b572672c55cc10  $d/fennel" | shasum -a 256 -c -
"$src/lua" "$d/fennel" --compile policy/choose.fnl > "$d/fennel.lua"
"$src/luac" -s -o "$d/fennel.luac" "$d/fennel.lua"
"$src/luac" -s -o "$d/choose.luac" policy/choose.lua
cc=aarch64-elf-gcc
set -- -O2 -ffreestanding -fno-stack-protector -fno-pie -fno-unwind-tables \
    -fno-asynchronous-unwind-tables -ffunction-sections -fdata-sections -I"$src" -Icoalesce
for unit in lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem lobject lopcodes lparser lstate lstring ltable ltm lundump lvm lzio; do
    obj="$d/core/$unit.o"
    if [ ! -f "$obj" ] || [ "$src/$unit.c" -nt "$obj" ] || [ policy/build.sh -nt "$obj" ]; then
        "$cc" "$@" '-Dluai_makeseed(L)=1u' -c "$src/$unit.c" -o "$obj"
    fi
done
"$cc" "$@" -Wall -Wextra -Werror -c policy/worker.c -o "$d/worker.o"
"$cc" "$@" -Wall -Wextra -Werror -mgeneral-regs-only -fno-jump-tables -c policy/supervisor.c -o "$d/supervisor.o"
"$cc" -c policy/chunks.S -o "$d/chunks.o"
"$cc" -c policy/veneer.S -o "$d/veneer.o"
./coalesce/build.sh
"$cc" --RTS=build/rts -gnat2022 -mgeneral-regs-only -O2 -fno-pie \
    -ffunction-sections -fdata-sections -fno-tree-loop-distribute-patterns \
    -Immu -Ipolicy -gnatet="$d/target.atp" -c policy/service.adb -o "$d/service.o"
# A synthesized memset here would bind EL1 to the user-mode SIMD libc.
if [ -n "$(aarch64-elf-nm -u "$d/service.o")" ]; then
    aarch64-elf-nm -u "$d/service.o" >&2
    exit 1
fi
"$cc" -DPOLICY_VM -DMMU_SPLIT -c mux/enable.S -o "$d/enable.o"
"$cc" -DPOLICY_VM -DTIMER_TEST -c policy/entry.S -o "$d/entry.o"
link_images() {
    g=$1
    shift
    mode=0
    for name do
        "$cc" -DMODE=$mode -c coalesce/stubs.S -o "$g/$name-user.o"
        "$cc" -nostdlib -Wl,-z,max-page-size=4096 -T policy/map.ld -Wl,--gc-sections,-Map="$g/$name.map" \
            "$g/entry.o" "$g/enable.o" "$g/$name-user.o" "$d/veneer.o" "$g/supervisor.o" \
            build/coalesce/actors-user.o build/coalesce/compiler-user.o build/coalesce/pages.o \
            build/coalesce/mapping.o build/coalesce/receipt.o build/coalesce/dispatch.o \
            build/coalesce/domain.o "$d/service.o" "$d/worker.o" "$d/chunks.o" "$d"/core/*.o \
            -Wl,--start-group -lc -lm -lgcc -Wl,--end-group -o "$g/$name.elf"
        aarch64-elf-objcopy -O binary "$g/$name.elf" "$g/$name.img"
        mode=$((mode + 1))
    done
}
link_images "$d" c lua fennel c-hang lua-hang fennel-hang
aarch64-elf-objdump -d "$d/lua.elf" > "$d/lua.dis"

# Guarded runs skip benchmarking. Keep the six original control images.
g="$d/guard"
mkdir -p "$g"
for unit in sextant deployment; do
    "$src/lua" "$d/fennel" --compile "policy/$unit.fnl" > "$g/$unit.lua"
done
LUA_PATH="$g/?.lua" "$src/lua" "$g/deployment.lua" > "$g/deployment.h"
"$cc" -DPOLICY_VM -DGUARDED -DMMU_SPLIT -c mux/enable.S -o "$g/enable.o"
"$cc" -DPOLICY_VM -DGUARDED -DTIMER_TEST -I"$g" -c policy/guard.S -o "$g/entry.o"
"$cc" "$@" -Wall -Wextra -Werror -mgeneral-regs-only -fno-jump-tables -c policy/guard.c -o "$g/supervisor.o"
link_images "$g" healthy spin poll cascade both late
aarch64-elf-objdump -d "$g/spin.elf" > "$g/spin.dis"
