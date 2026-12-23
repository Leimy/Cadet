#!/bin/sh
# Boot the test image from a disposable collection, isolated from guest.img.
set -eu
cd "$(dirname "$0")/.."
# The deterministic no-NIC fixture predates CPU discovery.
export CADET_NO_NIC_FIXTURE=1 CADET_CPUS=4
export CADET_ACCEL=${1:-tcg}
base=$PWD
d=$(mktemp -d build/native/check.XXXXXX)
echo "CPU loss on $CADET_ACCEL in $d"
cd "$d"
mkdir -p build/native data
ln -s "$base/spaces" spaces
ln -s "$base/disk" disk
ln -s "$base/sql" sql
ln -s "$base/build/policy" build/policy
ln -s "$base/build/storage" build/storage
ln -s "$base/build/native/outage.img" build/native/guest.img
for name in stranded long; do
    ln -s "$base/build/native/$name.elf" "build/native/$name.elf"
done
"$base/build/spaces/cadet" "$PWD/data" "$base/native/outage.fnl"
"$base/build/spaces/cadet" "$PWD/data" "$base/native/reopen-outage.fnl"
sqlite3 -cmd '.timeout 3000' data/sponsors.sqlite 'PRAGMA foreign_key_check' >fk
test ! -s fk
test "$(sqlite3 data/sponsors.sqlite 'SELECT count(*) FROM native_fences')" = 5
test "$(sqlite3 data/sponsors.sqlite "SELECT count(*) FROM attempts WHERE state='held'")" = 0
