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
mkdir "$d/pair"
CADET_REOPEN_PAIR=yes build/spaces/cadet "$d/pair" native/parallel.fnl
db="$d/pair/sponsors.sqlite"
held() {
    sqlite3 -cmd '.timeout 2000' "$db" "SELECT count(*) FROM attempts WHERE state='held'"
}
test "$(held)" = 2
i=0
while test "$(held)" != 0; do
    i=$((i+1))
    test "$i" -lt 250 || exit 1
    sleep 0.02
done
build/spaces/cadet "$d/pair" native/reopen-pair.fnl
test "$(sqlite3 "$db" 'SELECT count(*) FROM attempts')" = 13
test "$(sqlite3 "$db" 'SELECT count(*) FROM native_runs')" = 13
mkdir "$d/eight"
build/spaces/cadet "$d/eight" native/eight.fnl
sqlite3 "$d/eight/sponsors.sqlite" 'PRAGMA foreign_key_check' >"$d/fk"
test ! -s "$d/fk"
test "$(sqlite3 "$d/eight/sponsors.sqlite" 'SELECT count(*) FROM native_runs')" = 15
mkdir "$d/policy"
build/spaces/cadet "$d/policy" native/policy.fnl
db="$d/policy/sponsors.sqlite"
i=0
while test "$(held)" != 0; do
    i=$((i+1))
    test "$i" -lt 250 || exit 1
    sleep 0.02
done
build/spaces/cadet "$d/policy" native/reopen-policy.fnl
sqlite3 "$db" 'PRAGMA foreign_key_check' >"$d/fk"
test ! -s "$d/fk"
cmp "$d/boot.img" build/native/guest.img
echo "PASS unchanged guest image on $CADET_ACCEL"
