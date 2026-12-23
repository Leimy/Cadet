#!/bin/sh
# Use the barrier image in a private test tree. Leave the normal guest
# and the user's collection alone, even when a check fails.
set -eu
cd "$(dirname "$0")/.."
# The deterministic no-NIC fixture predates CPU discovery.
export CADET_NO_NIC_FIXTURE=1 CADET_CPUS=4
export CADET_ACCEL=${1:-tcg}
base=$PWD
d=$(mktemp -d build/native/check.XXXXXX)
cd "$d"
mkdir -p build/native data
ln -s "$base/spaces" spaces
ln -s "$base/disk" disk
ln -s "$base/sql" sql
ln -s "$base/build/policy" build/policy
ln -s "$base/build/storage" build/storage
ln -s "$base/build/native/race.img" build/native/guest.img
ln -s "$base/build/native/long.elf" build/native/long.elf
"$base/build/spaces/cadet" "$PWD/data" "$base/native/race.fnl"
sqlite3 -cmd '.timeout 3000' data/sponsors.sqlite 'PRAGMA foreign_key_check' >fk
test ! -s fk
