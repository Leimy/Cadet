#!/bin/sh
# Build ordinary Cadet first, then a separate pair of EL0 storage extensions.
set -eu
cd "$(dirname "$0")/.."
./display/live-build.sh
./spaces/repl.sh --build
d=build/warehouse
mkdir -p "$d/build/display" "$d/build/storage" "$d/proof"
cp build/storage/store "$d/build/storage/store"
./sql/build.sh --warehouse
./sql/build.sh --order-cut
./sql/build.sh --order-rollback
./fnl display/initial/pack.fnl --warehouse
cmp build/display/live.img "$d/build/display/live.img"
