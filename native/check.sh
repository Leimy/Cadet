#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export CADET_ACCEL=${1:-tcg}
case "$CADET_ACCEL" in hvf|tcg) ;; *) exit 2;; esac
d=$(mktemp -d build/native/check.XXXXXX)
export CADET_TEST="$d"
cp build/native/guest.img "$d/boot.img"
./native/link.sh "$d/price.elf" native/clerk.c
cat >"$d/units.c" <<'EOF'
#include "actor.h"
long actor(const Startup *start) { return cadet_get(start->work,UNITS); }
EOF
cat >"$d/loop.c" <<'EOF'
#include "actor.h"
long actor(const Startup *start) { (void)start; for (;;) {} }
EOF
./native/link.sh "$d/units.elf" "$d/units.c"
./native/link.sh "$d/loop.elf" "$d/loop.c"
./spaces/repl.sh --fresh native/check.fnl
# Only the copies in the collection can be reopened.
mv "$d/price.elf" "$d/original"
mv "$d/fee.elf" "$d/replacement"
build/spaces/cadet "$(cat "$d/root")" native/reopen.fnl
build/spaces/cadet "$(mktemp -d build/spaces/routes.XXXXXX)" native/routes.fnl
mkdir "$d/network"
test build/native/guest.img -ef build/net/stack.img
build/spaces/cadet "$d/network" net/repl.fnl
build/spaces/cadet "$d/system" native/system.fnl
build/spaces/cadet "$d/refuel" net/refuel.fnl
build/spaces/cadet "$d/refuel" net/refuel-reopen.fnl
mkdir "$d/pair"
CADET_REOPEN_PAIR=yes build/spaces/cadet "$d/pair" native/parallel.fnl
db="$d/pair/sponsors.sqlite"
# A detached worker may still be closing the WAL after the last receipt.
read_ledger() {
    sqlite3 -cmd '.timeout 3000' "$@"
}
held() {
    read_ledger "$db" "SELECT count(*) FROM attempts WHERE state='held'"
}
wait_for_receipts() {
    i=0
    while test "$(held)" != 0; do
        i=$((i+1))
        test "$i" -lt 250 || exit 1
        sleep 0.02
    done
}
test "$(held)" = 2
wait_for_receipts
build/spaces/cadet "$d/pair" native/reopen-pair.fnl
test "$(read_ledger "$db" 'SELECT count(*) FROM attempts')" = "$((9+${CADET_CPUS:-4}))"
test "$(read_ledger "$db" 'SELECT count(*) FROM native_runs')" = "$((9+${CADET_CPUS:-4}))"
mkdir "$d/eight"
build/spaces/cadet "$d/eight" native/eight.fnl
read_ledger "$d/eight/sponsors.sqlite" 'PRAGMA foreign_key_check' >"$d/fk"
test ! -s "$d/fk"
test "$(read_ledger "$d/eight/sponsors.sqlite" 'SELECT count(*) FROM native_runs')" = 15
for example in policy deadline percpu steal; do
    mkdir "$d/$example"
    build/spaces/cadet "$d/$example" "native/$example.fnl"
    if test "$example" = percpu; then
        CADET_PHASE=launch build/spaces/cadet "$d/$example" native/reopen-percpu.fnl
    fi
    db="$d/$example/sponsors.sqlite"
    wait_for_receipts
    build/spaces/cadet "$d/$example" "native/reopen-$example.fnl"
    read_ledger "$db" 'PRAGMA foreign_key_check' >"$d/fk"
    test ! -s "$d/fk"
done
./native/race.sh "$CADET_ACCEL"
./native/outage.sh "$CADET_ACCEL"
cmp "$d/boot.img" build/native/guest.img
echo "PASS unchanged guest image on $CADET_ACCEL"
