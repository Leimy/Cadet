#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
PATH="$KEEL_TOOLS/gnat-aarch64-darwin-16.1.0-1/bin:$PATH"
mkdir -p build/storage/proof build/storage/adapters
log=build/storage/adapters/check.log
if ! gnatprove -Pstorage/receipt_adapters.gpr --mode=check_all -U >"$log" 2>&1; then
    cat "$log"
    exit 1
fi
echo "SPARK legality checked for the SQLite adapters. Import assumptions in $log"
gnatprove -Pstorage/grants.gpr --mode=all --checks-as-errors=on --report=all \
    --level=2 --timeout=3 --no-inlining -j4 -U
