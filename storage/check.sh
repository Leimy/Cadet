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
    grep -q "KILL $1 commit" "$log"
    start "$1"
}
results() {
    sqlite3 "$db" "SELECT count(*) FROM results WHERE space='$1';"
}
./storage/install.sh "$db" shop storage/price.fnl 7 8 billing 50
start shop
boot 'shop stored rev=1 value=56 loads=1 spent=[1-9]'
start shop
boot 'shop recovered rev=1 value=56 loads=0 spent=0 '
test "$(results shop)" = 1
echo "PASS new guest and server recovered the committed value without loading code"

# Install a different function into the same named Space without relinking.
echo '(fn [s] (+ 4 (* (s.get :units) (s.get :rate))))' >"$d/fee.fnl"
./storage/install.sh "$db" shop "$d/fee.fnl" 7 8 shop 50
start shop pause
./storage/boot.sh "$accel" "$socket" &
guest=$!
wait_for PAUSED
./storage/install.sh "$db" shop "$d/fee.fnl" 7 9 shop 50
kill -CONT "$server"
wait "$guest"
guest=
grep -q 'shop stale rev=2 value=60' "$log"
stop_server
test "$(results shop)" = 1
start shop
boot 'shop stored rev=3 value=67 loads=1'
echo "PASS replaced program and rejected an obsolete result at commit"

for space in before after; do
    ./storage/install.sh "$db" "$space" storage/price.fnl 7 6 sponsor 50
    crash "$space"
    if [ "$space" = before ]; then
        test "$(results before)" = 0
        boot 'before stored rev=1 value=42 loads=1'
    else
        boot 'after recovered rev=1 value=42 loads=0 spent=0 '
    fi
    test "$(results "$space")" = 1
done
echo "PASS killed SQLite server before commit and after commit before ACK"

echo '(fn [s] (while true nil))' >"$d/loop.fnl"
./storage/install.sh "$db" spin "$d/loop.fnl" 1 1 test 2
start spin
boot 'spin exhausted rev=1 .* loads=1 spent=[1-9]'
test "$(results spin)" = 0
test "$(sqlite3 "$db" 'PRAGMA integrity_check;')" = ok
test "$(sqlite3 "$db" 'SELECT count(*) FROM results JOIN programs USING(space,revision) WHERE spent+returned != hz*ms/1000 OR returned<=0 OR reads!=3;')" = 0
echo "PASS real timer exhaustion without publication, grant accounting and database integrity"
