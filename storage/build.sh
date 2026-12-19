#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/storage
cc -std=c17 -Wall -Wextra -Werror -O2 storage/server.c -lsqlite3 -o build/storage/store
./formula/build.sh
./native/build.sh
