#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
runtime=native
. ./storage/harness.sh
export CADET_DB="$db" CADET_TEST="$d"
export CADET_ACCEL="$accel"
cat >"$d/units.c" <<'EOF'
#include "actor.h"
long actor(const Startup *s) { return cadet_get(s->work,UNITS); }
EOF
cat >"$d/spin.c" <<'EOF'
#include "actor.h"
long actor(const Startup *s) { (void)s; for (;;) {} }
EOF
./native/link.sh "$d/clerk.elf" native/clerk.c
./native/link.sh "$d/units.elf" "$d/units.c"
./native/link.sh "$d/spin.elf" "$d/spin.c"
echo "short" >"$d/broken.elf"
CADET_PHASE=setup ./spaces/repl.sh --fresh storage/native.fnl
reopen() {
    CADET_PHASE="$1" build/spaces/cadet "$(cat "$d/root")" storage/native.fnl
}
checksql "SELECT count(*) FROM programs WHERE space='quote'" 1
start quote
boot 'quote wrong-runtime rev=1 .* loads=0 spent=0 ' fennel
checksql "SELECT count(*) FROM attempts" 0

crash quote before
grep -q 'KILL before commit' "$log"
test "$(results quote)" = 0
checksql "SELECT count(*) FROM attempts WHERE space='quote' AND state='ready'
 AND total=42 AND reads=3 AND spent>0 AND charge_ns=(spent*1000000000+hz-1)/hz
 AND spent+returned=hz/20" 1
paid=$(balance billing)
echo "Before restart $paid"
reopen paid
# A completely new QEMU and listener have only the committed receipt.
start quote
boot 'quote recovered rev=1 value=42 loads=0 spent=0 '
reopen import
reopen again
echo "After restart  $(balance billing)"
test "$paid" = "$(balance billing)"
test "$(results quote)" = 1
checksql "SELECT count(*) FROM attempts WHERE sponsor='billing'" 1
checksql "SELECT state FROM attempts WHERE space='quote'" published
echo "PASS one paid native execution, one answer, idempotent fork import and deletion preserved"

# A Fennel job cannot spend a fresh 50 ms from this same account.
./storage/install.sh "$db" shop storage/price.fnl 7 8 billing 50
start shop
boot 'shop wrong-runtime rev=1 .* loads=0 spent=0 '
start shop
boot 'shop unfunded rev=1 .* loads=0 spent=0 ' fennel
test "$paid" = "$(balance billing)"
reopen live
reopen receipt
checksql "SELECT count(*) FROM attempts WHERE sponsor='billing'" 2
echo "PASS shared ledger and runtime check before admission"

crash after
paid=$(balance other)
start after
boot 'after recovered rev=1 value=42 loads=0 spent=0 '
test "$paid" = "$(balance other)"
crash lost
start lost
boot 'lost held rev=1 .* loads=0 spent=0 '
checksql "SELECT held_ns FROM balances WHERE sponsor='other'" 50000000
checksql "SELECT count(*) FROM attempts WHERE space='lost' AND state='held' AND charge_ns IS NULL" 1
echo "PASS lost acknowledgement and lost receipt have different outcomes"

crash obsolete before
reopen edit
start obsolete
boot 'obsolete recovered rev=1 value=42 loads=0 spent=0 '
start unused
boot 'unused stored rev=1 value=7 loads=1 spent=[1-9]'
start changed
boot 'changed stored rev=1 value=42 loads=1 spent=[1-9]'
start bad
boot 'bad fault rev=1 .* loads=1 spent=0 '
checksql "SELECT charge_ns FROM attempts WHERE space='bad' AND state='fault'" 0
start looping
boot 'looping exhausted rev=1 .* loads=1 spent=[1-9]'
start looping
boot 'looping exhausted rev=1 .* loads=0 spent=0 '
checksql "SELECT spent_ns FROM balances WHERE sponsor='loop'" 2000000
reopen finish
id=$(sqlite3 "$db" "SELECT id FROM attempts WHERE space='lost'")
"$store" forfeit "$db" other "$id"
start lost
boot 'lost forfeited rev=1 .* loads=0 spent=0 '
checksql "SELECT count(*) FROM attempts WHERE space='lost'" 1
checksql "SELECT count(*) FROM balances WHERE available_ns<0 OR
 funded_ns!=available_ns+spent_ns+held_ns+forfeited_ns" 0
checksql "PRAGMA integrity_check" ok
echo "PASS stale program and input checks, actual reads, rejected ELF and exhaustion"
