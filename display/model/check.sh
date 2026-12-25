#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/display/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp display/model/Collection.* "$out/"
cd "$out"
for mode in Collection Early Overwrite AcceptOld; do
    if [ "$mode" != Collection ]; then
        sed "s/$mode = FALSE/$mode = TRUE/" Collection.cfg >"$mode.cfg"
    fi
    status=0
    "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
        -config "$mode.cfg" Collection.tla >"$mode.log" 2>&1 || status=$?
    if [ "$mode" = Collection ]; then
        [ "$status" = 0 ] || { tail -30 "$mode.log"; exit 1; }
        grep 'distinct states found' "$mode.log"
    else
        invariant=Durable
        if [ "$mode" = AcceptOld ]; then invariant=Fresh; fi
        [ "$status" != 0 ] && grep "Invariant $invariant is violated" "$mode.log" || exit 1
        grep '^State ' "$mode.log"
    fi
done
