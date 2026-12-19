#!/bin/sh
# Host tools for the Fennel REPL and policy compiler. No guest build.
set -eu
cd "$(dirname "$0")/.."
d=build/policy
src=build/lua/lua-5.4.8/src
mkdir -p "$d"
if [ ! -x "$src/luac" ] || [ ! -x "$src/lua" ] || [ ! -f "$src/liblua.a" ]; then ./coalesce/lua.sh; fi
if [ ! -f "$d/fennel" ]; then
    curl -fLsS https://fennel-lang.org/downloads/fennel-1.5.3 -o "$d/fennel.part"
    mv "$d/fennel.part" "$d/fennel"
fi
echo "7edd9c6b0bb055e29434e655766100609c255be021336f5bb2b572672c55cc10  $d/fennel" | shasum -a 256 -c -
