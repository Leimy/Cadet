#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/net/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp net/model/Dma.* "$out/"
cd "$out"
run_model() {
    name=$1
    if [ "$name" != Dma ]; then
        sed "s/$name = FALSE/$name = TRUE/" Dma.cfg > "$name.cfg"
    fi
    status=0
    "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
        -config "$name.cfg" Dma.tla >"$name.log" 2>&1 || status=$?
    if [ "$name" = Dma ]; then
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
run_model Dma
run_model Bypass 'Invariant Confined is violated'
run_model EarlyReuse 'Invariant NoReuse is violated'
run_model KeepBar 'Invariant Withdrawn is violated'
run_model StaleIRQ 'Invariant NoStaleIRQ is violated'
run_model SkipCheck 'Invariant Provisioned is violated'
