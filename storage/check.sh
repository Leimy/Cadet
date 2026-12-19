#!/bin/sh
# Each check gets a new database. No personal Space or journal is opened.
set -eu
cd "$(dirname "$0")/.."
accel=${1:-tcg}
case "$accel" in tcg|hvf) ;; *) exit 2 ;; esac
d=$(mktemp -d build/storage/check.XXXXXX)
db=$d/spaces.sqlite
echo "SQLite Space on $accel in $db"
server=
guest=
serial=0
stop_server() {
    if [ -n "$server" ]; then
        kill -CONT "$server" 2>/dev/null || true
        kill "$server" 2>/dev/null || true
        wait "$server" || true
        server=
    fi
}
stop_guest() {
    if [ -n "$guest" ]; then
        kill "$guest" 2>/dev/null || true
        wait "$guest" 2>/dev/null || true
        guest=
    fi
}
trap 'stop_guest; stop_server' EXIT
trap 'exit 1' INT TERM
wait_for() {
    i=0
    until grep -q "$1" "$log"; do
        i=$((i+1))
        if [ "$i" -ge 200 ] || ! kill -0 "$server" 2>/dev/null; then
            cat "$log"
            exit 1
        fi
        sleep 0.02
    done
}
start() {
    serial=$((serial+1))
    socket=$d/s$serial
    log=$d/server$serial.log
    build/storage/store serve "$db" "$1" "$socket" ${2:+"$2"} >"$log" 2>&1 &
    server=$!
    wait_for READY
}
boot() {
    ./storage/boot.sh "$accel" "$socket" || { cat "$log"; exit 1; }
    grep -q "$1" "$log" || { cat "$log"; exit 1; }
    cat "$log"
    stop_server
}
crash() {
    start "$1" "$1"
    ./storage/boot.sh "$accel" "$socket" >"$d/$1-guest.log" 2>&1 &
    guest=$!
    # Don't wait indefinitely on a healthy listener if the guest never boots.
    i=0
    while kill -0 "$server" 2>/dev/null; do
        i=$((i+1))
        if [ "$i" -ge 400 ]; then
            cat "$log" "$d/$1-guest.log"
            exit 1
        fi
        sleep 0.02
    done
    code=0
    wait "$server" || code=$?
    server=
    stop_guest
    cat "$log"
    test "$code" = 137
    grep -q "KILL " "$log"
    start "$1"
}
results() {
    sqlite3 "$db" "SELECT count(*) FROM results WHERE space='$1';"
}
store=build/storage/store
balance() {
    "$store" balance "$db" "$1"
}
checksql() {
    actual=$(sqlite3 "$db" "$1")
    if [ "$actual" != "$2" ]; then
        echo "$1 returned '$actual', expected '$2'" >&2
        exit 1
    fi
}
cat >"$d/deposit.fnl" <<'EOF'
(local db (os.getenv :CADET_DB))
(assert (= 50000000 (. (cadet.deposit :billing 50 :initial db) :funded)))
(local b (cadet.balance :billing db))
(assert (and (= b.unit :ns) (= b.available 50000000) (= b.held b.spent b.forfeited 0)))
EOF
CADET_DB="$db" ./spaces/repl.sh --fresh "$d/deposit.fnl"
"$store" fund "$db" billing 50 initial
checksql "SELECT funded_ns FROM balances WHERE sponsor='billing'" 50000000
if "$store" fund "$db" billing 51 initial 2>"$d/rejected"; then exit 1; fi
"$store" fund "$db" shop 100 initial
"$store" fund "$db" sponsor 200 initial
"$store" fund "$db" test 2 initial
./storage/install.sh "$db" shop storage/price.fnl 7 8 billing 50
start shop
boot 'shop stored rev=1 value=56 loads=1 spent=[1-9]'
first=$(balance billing)
start shop
boot 'shop recovered rev=1 value=56 loads=0 spent=0 '
test "$first" = "$(balance billing)"
echo "$first"
test "$(results shop)" = 1
echo "PASS new guest and server recovered the committed value without loading code"

# Install a different function into the same named Space without relinking.
echo '(fn [s] (+ 4 (* (s.get :units) (s.get :rate))))' >"$d/fee.fnl"
./storage/install.sh "$db" shop "$d/fee.fnl" 7 8 shop 50
./storage/install.sh "$db" commute storage/price.fnl 1 1 shop 60
start shop pause
./storage/boot.sh "$accel" "$socket" &
guest=$!
wait_for PAUSED
# The reservation is durable. A second server cannot start the same job.
(
    server= guest= serial=100
    trap 'stop_server' EXIT
    start shop
    boot 'shop held rev=2 .* loads=0 spent=0 '
    # A different Space sharing the account cannot use the held credit either.
    start commute
    boot 'commute unfunded rev=1 .* loads=0 spent=0 '
)
checksql "SELECT held_ns FROM balances WHERE sponsor='shop'" 50000000
./storage/install.sh "$db" shop "$d/fee.fnl" 7 9 shop 50
kill -CONT "$server"
wait "$guest"
guest=
grep -q 'shop stale rev=2 value=60' "$log"
stop_server
test "$(results shop)" = 1
checksql "SELECT state FROM attempts WHERE space='shop' AND revision=2 AND charge_ns>0" stale
start shop
boot 'shop stored rev=3 value=67 loads=1'
echo "PASS replaced program and rejected an obsolete result at commit"

for space in before after; do
    ./storage/install.sh "$db" "$space" storage/price.fnl 7 6 sponsor 50
    crash "$space"
    paid=$(balance sponsor)
    if [ "$space" = before ]; then
        test "$(results before)" = 0
        checksql "SELECT state FROM attempts WHERE space='before'" ready
    fi
    boot "$space recovered rev=1 value=42 loads=0 spent=0 "
    test "$paid" = "$(balance sponsor)"
    echo "$paid"
    checksql "SELECT count(*) FROM attempts WHERE space='$space' AND state='published'" 1
    test "$(results "$space")" = 1
done
echo "PASS both publication crashes recovered one receipt, one debit and one answer"

# A ready receipt pays for work already done. It cannot revive old data.
./storage/install.sh "$db" before storage/price.fnl 7 7 sponsor 50
crash before
./storage/install.sh "$db" before storage/price.fnl 7 8 sponsor 50
boot 'before stored rev=3 value=56 loads=1'
checksql "SELECT state FROM attempts WHERE space='before' AND revision=2 AND charge_ns>0" stale
checksql "SELECT count(*) FROM results WHERE space='before' AND revision=2" 0
echo "PASS recovery rejected a paid receipt superseded during downtime"

# A crash before the receipt leaves no evidence of elapsed CPU time.
"$store" fund "$db" train 50 initial
./storage/install.sh "$db" lost storage/price.fnl 7 6 train 50
crash lost
boot 'lost held rev=1 .* loads=0 spent=0 '
checksql "SELECT held_ns||','||spent_ns||','||available_ns FROM balances WHERE sponsor='train'" 50000000,0,0
id=$(sqlite3 "$db" "SELECT id FROM attempts WHERE space='lost'")
if "$store" forfeit "$db" billing "$id" 2>"$d/wrong"; then exit 1; fi
"$store" forfeit "$db" train "$id"
checksql "SELECT forfeited_ns||','||spent_ns FROM balances WHERE sponsor='train'" 50000000,0
start lost
boot 'lost unfunded rev=1 .* loads=0 spent=0 '
"$store" fund "$db" train 50 restart
start lost
boot 'lost stored rev=1 value=42 loads=1'
echo "PASS unknown work stays held until explicit settlement, refuel survives restart"

echo '(fn [s] (while true nil))' >"$d/loop.fnl"
./storage/install.sh "$db" spin "$d/loop.fnl" 1 1 test 2
start spin
boot 'spin exhausted rev=1 .* loads=1 spent=[1-9]'
test "$(results spin)" = 0
start spin
boot 'spin unfunded rev=1 .* loads=0 spent=0 '
checksql "SELECT available_ns FROM balances WHERE sponsor='test'" 0
"$store" fund "$db" test 2 refill
start spin
boot 'spin exhausted rev=1 .* loads=1 spent=[1-9]'
checksql "SELECT count(*) FROM attempts WHERE space='spin' AND state='exhausted'" 2
echo '(fn [s] (s.get :missing))' >"$d/fault.fnl"
"$store" fund "$db" test 50 fault
./storage/install.sh "$db" broken "$d/fault.fnl" 1 1 test 50
start broken
boot 'broken fault rev=1 .* loads=1 spent=[1-9]'
checksql "SELECT count(*) FROM attempts WHERE state='fault' AND charge_ns>0" 1
checksql "SELECT count(*) FROM balances WHERE available_ns<0 OR held_ns!=0 OR funded_ns!=available_ns+spent_ns+forfeited_ns" 0
checksql "SELECT count(*) FROM attempts WHERE spent IS NOT NULL AND
 (charge_ns!=(spent*1000000000+hz-1)/hz OR spent+returned!=grant_ns/1000000*hz/1000)" 0
test "$(sqlite3 "$db" 'PRAGMA integrity_check;')" = ok
test "$(sqlite3 "$db" 'SELECT count(*) FROM results JOIN programs USING(space,revision) WHERE spent+returned != hz*ms/1000 OR returned<=0 OR reads!=3;')" = 0
echo "PASS real timer exhaustion without publication, grant accounting and database integrity"
