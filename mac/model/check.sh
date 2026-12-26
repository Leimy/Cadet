#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/vz/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp mac/model/Vsock.cfg mac/model/Vsock.tla "$out/"
cd "$out"
check() {
    sed "s/$1 = FALSE/$1 = TRUE/" Vsock.cfg >test.cfg
    status=0
    "$java" -Xmx256m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
        -config test.cfg Vsock.tla >"$1.log" 2>&1 || status=$?
    if [ "$1" = Vsock ]; then
        [ "$status" = 0 ] || { tail -25 "$1.log"; exit 1; }
        grep 'distinct states found' "$1.log"
    else
        [ "$status" != 0 ] && grep -Fq "Invariant $2 is violated" "$1.log" ||
            { tail -25 "$1.log"; exit 1; }
        echo "$1 violated $2 as expected"
        grep '^State ' "$1.log"
    fi
}
check Vsock
check TrustLength Contained
check RepostEarly Exclusive
check UsePeerAddress Bounded
