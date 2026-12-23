#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export CADET_ACCEL=${1:-tcg}
case "$CADET_ACCEL" in hvf|tcg) ;; *) exit 2;; esac
d=$(mktemp -d build/native/detach.XXXXXX)
export CADET_TEST="$d"
echo "Detached native jobs in $d on $CADET_ACCEL"
# Read one input before and one after the disconnection. Keep a generous
# margin under the 250 ms grant for the emulated clock and timer delivery.
cat >"$d/slow.c" <<'EOF'
#include "actor.h"
static unsigned long now(void) {
    unsigned long ticks;
    asm volatile("isb; mrs %0,cntvct_el0":"=r"(ticks));
    return ticks;
}
long actor(const Startup *start) {
    long units=cadet_get(start->work,UNITS);
    unsigned long begin=now();
    while (now()-begin<start->frequency*150/1000) {}
    return units*cadet_get(start->work,RATE);
}
EOF
./native/link.sh "$d/slow.elf" "$d/slow.c"
CADET_PHASE=leave ./spaces/repl.sh --fresh native/detach.fnl
root=$(cat "$d/root")
db=$root/sponsors.sqlite
# QEMU can exit just before the detached worker finishes closing the WAL.
read_ledger() { sqlite3 -cmd '.timeout 3000' "$db" "$@"; }
reopen() { CADET_PHASE="$1" build/spaces/cadet "$root" native/detach.fnl; }
check_finished() {
    pid=$(cat "$d/guest")
    i=0
    while kill -0 "$pid" 2>/dev/null; do
        i=$((i+1))
        test "$i" -lt 250 || { echo "Guest did not shut down"; exit 1; }
        sleep 0.02
    done
    # Wall time includes gaps between turns. Bill only dispatched intervals.
    test "$(read_ledger "SELECT count(*) FROM attempts a JOIN native_runs r ON r.attempt=a.id
        WHERE a.space='@$1' AND a.state='published' AND a.reads=3 AND a.spent>0
          AND (r.finished-r.started)*1000>=150*a.hz
          AND a.spent=(SELECT sum(finished-started) FROM native_slices WHERE attempt=a.id)
          AND a.charge_ns=(a.spent*1000000000+a.hz-1)/a.hz")" = 1
}
check_left() {
    # The process has exited while the clerk still owns the grant.
    test "$(read_ledger "SELECT state FROM attempts WHERE space='@$1'")" = held
    echo "REPL gone with $1 still held"
    if [ "$1" = invoice ]; then reopen monitor; fi
    check_finished "$1"
}
check_left invoice
reopen collect
CADET_PHASE=drop build/spaces/cadet "$root" native/detach.fnl &
client=$!
trap 'kill "$client" 2>/dev/null || true' EXIT
i=0
until test -f "$d/kill-test-repl"; do
    kill -0 "$client"
    i=$((i+1))
    test "$i" -lt 500 || exit 1
    sleep 0.01
done
kill -KILL "$client"
code=0
wait "$client" || code=$?
trap - EXIT
test "$code" = 137
check_left interrupted
reopen edit
reopen retry
check_finished replay
reopen replay
test "$(read_ledger 'SELECT count(*) FROM attempts')" = 6
test "$(read_ledger "SELECT count(*) FROM attempts a JOIN network_grants n ON n.attempt=a.id
    WHERE a.sponsor='uplink' AND a.state='published' AND n.actor='nic'
      AND spent>0 AND returned>0 AND spent+returned=a.hz*50/1000")" = 3
test "$(read_ledger 'SELECT count(*) FROM results')" = 3
test "$(read_ledger 'SELECT count(*) FROM balances WHERE held_ns=0 AND available_ns+spent_ns=funded_ns')" = 2
echo "PASS three clerk receipts and three NIC refunds after disconnect or EOF"
