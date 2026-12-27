#!/bin/sh
# Run a checkout-local Fennel tool, with no global Lua/Fennel installation.
set -eu
cd "$(dirname "$0")"
lua=build/lua/lua-5.4.8/src
run=build/policy/host-fnl
if [ "${CADET_BUNDLE:-}" = 1 ]; then exec "$run" "$@"; fi
if [ ! -f "$lua/liblua.a" ] || [ ! -f build/policy/fennel ]; then ./policy/host.sh; fi
if [ ! -x "$run" ] || [ host/runner.m -nt "$run" ] || [ host/io.inc -nt "$run" ] || [ host/child.inc -nt "$run" ] || [ spaces/process.h -nt "$run" ] || [ "$lua/liblua.a" -nt "$run" ]; then
    cc -O2 -Wall -Wextra -Werror -fobjc-arc -framework Foundation -lz -I"$lua" host/runner.m "$lua/liblua.a" -o "$run.$$"
    mv "$run.$$" "$run"
fi
exec "$run" "$@"
