#!/bin/sh
# Build the full compiler, as distinct from the precompiled farm policy.
set -eu
cd "$(dirname "$0")/../.."
. ./env.sh
src=build/lua/lua-5.4.8/src
d=build/net/web
image=station_image
if [ "${1:-}" = --desktop ]; then
    d=build/vz
    image=third_image
fi
dir=$d/repl-objects
mkdir -p "$dir"
./policy/host.sh
# Embed the library section of the pinned single-file distribution.
sed -n '/^local fennel = nil$/,/^fennel = require("fennel")$/p' build/policy/fennel |
    # Let the guest handle a complete named definition before the upstream
    # REPL turns it into a persistent *local* that would shadow Space switches.
    # Fail on compiler drift. Do not change the host's compiler.
    awk '/^        if not_eof_3f then$/ {
        print "        if not_eof_3f and opts.definition and opts.definition(form, src_string) then"
        print "          utils.root.options = old_root_options"
        print "          return loop()"
        print "        end"
        hooks++
    } {print} END {if (hooks != 1) exit 1}' > "$dir/compiler.lua"
grep -q '^fennel = require("fennel")$' "$dir/compiler.lua"
sed -e "/^-- INSERT COMPILER/r $dir/compiler.lua" -e '/^-- INSERT ENVIRONMENT/r net/web/environment.lua' net/web/repl.lua > "$dir/start.lua"
"$src/luac" -s -o "$dir/start.luac" "$dir/start.lua"
cp net/web/site.fnl "$dir/site.fnl"
(cd "$dir" && aarch64-elf-ld -r -b binary start.luac site.fnl -o embed.o)
aarch64-elf-objcopy --rename-section .data=.rodata,alloc,load,readonly,data,contents "$dir/embed.o"
# Keep only the libraries and debug queries the compiler needs.
sed '/{"dofile",/d; /{"loadfile",/d' "$src/lbaselib.c" > "$dir/lbaselib.c"
sed '/^  {"/ { /"getinfo"/!{ /"traceback"/!d; }; }' "$src/ldblib.c" > "$dir/ldblib.c"
set -- -target aarch64-none-elf -mabi=aapcs-soft -mgeneral-regs-only -ffp-contract=off \
    -ffreestanding -fno-pie -ffunction-sections -fdata-sections -fno-stack-protector \
    -fno-asynchronous-unwind-tables -Os -std=gnu11 -fno-builtin -DNDEBUG \
    -isystem "$(dirname "$(aarch64-elf-gcc -print-file-name=libc.a)")/../include" \
    -I"$src" -Inative -Ibuild/sql/sqlite-amalgamation-3550000 -include net/web/repl.h
objects=""
for unit in lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem lobject lopcodes lparser lstate lstring ltable ltm lundump lvm lzio lauxlib lbaselib lstrlib ltablib lutf8lib ldblib; do
    obj="$dir/$unit.o"
    file="$src/$unit.c"
    case "$unit" in lbaselib|ldblib) file="$dir/$unit.c";; esac
    if [ ! -f "$obj" ] || [ "$file" -nt "$obj" ] || [ net/web/repl.h -nt "$obj" ] || [ net/web/repl-build.sh -nt "$obj" ]; then
        clang "$@" -c "$file" -o "$obj"
    fi
    objects="$objects $obj"
done
if [ "$image" = third_image ]; then set -- "$@" -DCADET_DESKTOP; fi
clang "$@" -Wall -Wextra -Werror -c net/web/repl.c -o "$dir/repl.o"
clang "$@" -c build/sql/compiler-rt-21.1.8.src/lib/builtins/truncdfsf2.c -o "$dir/trunc.o"
aarch64-elf-ar p "$(aarch64-elf-gcc -print-file-name=libc.a)" libc_a-ctype_.o > "$dir/ctype.o"
aarch64-elf-gcc -c net/web/unwind.S -o "$dir/unwind.o"
aarch64-elf-objcopy --globalize-symbol=sqlite3AtoF build/sql/sqlite3.o "$dir/support.o"
aarch64-elf-ld -z max-page-size=4096 --gc-sections --defsym="$image=1" -T sql/engine.ld \
    "$dir/repl.o" "$dir/unwind.o" "$dir/embed.o" $objects "$dir/support.o" build/vz/sql/libc.o \
    "$dir/ctype.o" "$dir/trunc.o" build/sql/rt-*.o build/native/libcadet.a -o "$d/repl-engine.elf"
if [ "$image" = third_image ]; then exit 0; fi
id=$(shasum -a 256 "$d/repl-engine.elf" | cut -d ' ' -f1)
./native/link.sh "$d/repl.elf" sql/start.S -DSTATION_SPACE "-DENGINE_ID=\"$id\""
aarch64-elf-size "$d/repl-engine.elf"
"$src/lua" mac/pack.lua --web
# The terminal process has no Fennel dependency at runtime.
"$src/lua" build/policy/fennel --no-fennelrc --require-as-include --skip-include host \
    --compile net/web/run.fnl > "$d/relay.lua"
cc -O2 -Wall -Wextra -Werror -fobjc-arc -framework Foundation -lz -I"$src" \
    '-DCADET_LUA_ENTRY="build/net/web/relay.lua"' host/runner.m "$src/liblua.a" -o "$d/relay"
