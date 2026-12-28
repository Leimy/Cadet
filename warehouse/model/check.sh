#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/warehouse/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp warehouse/model/Widgets.* "$out/"
cd "$out"
model=Widgets
run_model() {
    name=$1
    if [ "$name" != "$model" ]; then
        sed "s/$name = FALSE/$name = TRUE/" "$model.cfg" > "$name.cfg"
    fi
    status=0
    "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
        -config "$name.cfg" "$model.tla" >"$name.log" 2>&1 || status=$?
    if [ "$name" = "$model" ]; then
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
run_model Widgets
run_model Revive 'Invariant Backed is violated'
run_model DoubleSale 'Invariant Conserved is violated'
run_model DoubleClose 'Invariant Conserved is violated'
run_model Timeout 'Invariant Backed is violated'
run_model SplitClose 'Invariant Published is violated'
run_model Reissue 'Invariant Published is violated'
