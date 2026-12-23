#!/bin/sh
# Pure SPARK policy in the Mac ledger. No binder, runtime or guest changes.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
host="$KEEL_TOOLS/gnat-aarch64-darwin-16.1.0-1/bin/gcc"
if [ ! -x "$host" ]; then
    echo "Run ./tools.sh to add the macOS GNAT compiler for the hosted ledger." >&2
    exit 1
fi
d=build/storage
mkdir -p "$d"
"$host" -gnat2022 -mmacosx-version-min=13.0 -O2 -c storage/grants.adb -o "$d/grants.o"
cc -std=c17 -Wall -Wextra -Werror -O2 storage/server.c "$d/grants.o" -lsqlite3 -o "$d/store.$$"
mv "$d/store.$$" "$d/store"
