#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/native/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp native/model/Migration.* "$out/"
cd "$out"
run_model() {
    name=$1
    if [ "$name" != Migration ]; then
        sed "s/$name = FALSE/$name = TRUE/" Migration.cfg > "$name.cfg"
    fi
    status=0
    "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
        -config "$name.cfg" Migration.tla >"$name.log" 2>&1 || status=$?
    if [ "$name" = Migration ]; then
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
run_model Migration
run_model DoubleRun 'Invariant Exclusive is violated'
run_model StaleResume 'Invariant Fresh is violated'
run_model WrongSponsor 'Invariant Conserved is violated'
run_model ResetGrant 'Invariant Conserved is violated'
run_model BillQueue 'Invariant Conserved is violated'
