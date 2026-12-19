#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/relief/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp relief/model/Relief.* "$out/"
cd "$out"
run_model() {
    name=$1
    if [ "$name" != Relief ]; then
        sed "s/$name = FALSE/$name = TRUE/" Relief.cfg > "$name.cfg"
    fi
    status=0
    "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
        -config "$name.cfg" Relief.tla >"$name.log" 2>&1 || status=$?
    if [ "$name" = Relief ]; then
        [ "$status" = 0 ] || { tail -25 "$name.log"; exit 1; }
        grep 'distinct states found' "$name.log" | tail -1
    else
        if [ "$status" = 0 ] || ! grep -Fq "$2" "$name.log"; then
            tail -25 "$name.log"
            exit 1
        fi
        echo "$name produced $2"
        grep '^State ' "$name.log"
    fi
}
run_model Relief
run_model BlindStore 'Invariant OneWinner is violated'
run_model ChargeLoser 'Invariant Conserved is violated'
run_model IgnoreRevoke 'Invariant Authorized is violated'
run_model NeedAck 'Temporal property Independent was violated'
