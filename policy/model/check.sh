#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/policy/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp policy/model/Guard.* "$out/"
cd "$out"
run_model() {
    name=$1
    if [ "$name" != Guard ]; then
        sed "s/$name = FALSE/$name = TRUE/" Guard.cfg > "$name.cfg"
    fi
    status=0
    "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
        -config "$name.cfg" Guard.tla >"$name.log" 2>&1 || status=$?
    if [ "$name" = Guard ]; then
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
run_model Guard
run_model Late 'Invariant Fresh is violated'
run_model BillParent 'Invariant Independent is violated'
run_model Refund 'Invariant NoRefund is violated'
run_model Renew 'Temporal property BoundedChain was violated'
