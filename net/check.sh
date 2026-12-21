#!/bin/sh
# One fresh VM per mode per round. Only the host peer sees the wire.
set -eu
cd "$(dirname "$0")/.."
accel=$1
runs=$2
case "$accel" in hvf|tcg) ;; *) exit 2 ;; esac
[ "$runs" -gt 0 ]
case "${3:-all}" in
    traffic) set -- echo yield ;;
    stack) set -- stack ;;
    sleep) set -- sleep ;;
    all) set -- echo yield tamper fence unbound ;;
    *) exit 2 ;;
esac
out=build/net/$accel
mkdir -p "$out"
for mode do
    i=1
    while [ "$i" -le "$runs" ]; do
        log="$out/$mode-$i.log"
        if ! timeout 10 build/net/peer "$accel" "$mode" >"$log" 2>&1; then
            cat "$log"
            exit 1
        fi
        grep -q '^PASS ' "$log"
        i=$((i+1))
    done
    printf '%s  %s  %s boots  ' "$accel" "$mode" "$runs"
    tail -1 "$log"
done
