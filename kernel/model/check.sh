#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/kernel/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp kernel/model/Claim.tla kernel/model/Claim.cfg "$out/"
cd "$out"
check() {
    name=$1
    if [ "$name" != Claim ]; then
        sed "s/$name = FALSE/$name = TRUE/" Claim.cfg >"$name.cfg"
    fi
    status=0
    "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
        -config "$name.cfg" Claim.tla >"$name.log" 2>&1 || status=$?
    if [ "$name" = Claim ]; then
        [ "$status" = 0 ] || { tail -30 "$name.log"; exit 1; }
        grep 'distinct states found' "$name.log" | tail -1
    else
        [ "$status" != 0 ] && grep -Fq "Invariant $2 is violated" "$name.log" ||
            { tail -30 "$name.log"; exit 1; }
        echo "$name violated $2 as expected"
        grep '^State ' "$name.log"
    fi
}
check Claim
check IgnoreActor Exclusive
check IgnoreCPU NoDisplacement
