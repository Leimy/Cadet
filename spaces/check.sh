#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
src=build/lua/lua-5.4.8/src
mkdir -p build/spaces
cc -std=c17 -Wall -Wextra -Werror -O2 -I"$src" spaces/loopback.c "$src/liblua.a" -lm -o build/spaces/loopback
./build/spaces/loopback
