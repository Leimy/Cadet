# Shared disposable QEMU, storage server and crash fixtures.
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
    ./storage/boot.sh "$accel" "$socket" "${2:-$runtime}" || { cat "$log"; exit 1; }
    grep -q "$1" "$log" || { cat "$log"; exit 1; }
    cat "$log"
    stop_server
}
crash() {
    start "$1" "${2:-$1}"
    ./storage/boot.sh "$accel" "$socket" "$runtime" >"$d/$1-guest.log" 2>&1 &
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
