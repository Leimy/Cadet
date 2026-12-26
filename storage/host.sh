#!/bin/sh
# SPARK policy and SQLite adapter in the Mac ledger. No binder, runtime or guest changes.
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
for unit in grants reconciliation receipt_store; do
    "$host" -gnat2022 -mmacosx-version-min=13.0 -O2 -Istorage -c "storage/$unit.adb" -o "$d/$unit.o"
done
# Only the argv/stdio shim needs to suppress references to libgnat.
"$host" -gnat2022 -mmacosx-version-min=13.0 -O2 -gnatp -Istorage -c storage/receipt_host.adb -o "$d/receipt_host.o"
out=$d/store
if [ "${1:-}" = --vz ]; then
    out=build/vz/store
    set -- -DCADET_VZ
else
    set --
fi
cc "$@" -std=c17 -Wall -Wextra -Werror -O2 -Dmain=store_main storage/server.c \
    "$d/receipt_host.o" "$d/receipt_store.o" "$d/reconciliation.o" "$d/grants.o" -lsqlite3 -o "$out.$$"
mv "$out.$$" "$out"
