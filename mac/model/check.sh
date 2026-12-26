#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/vz/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp mac/model/*.cfg mac/model/*.tla "$out/"
cd "$out"
check() {
    sed "s/$1 = FALSE/$1 = TRUE/" "$model.cfg" >test.cfg
    status=0
    "$java" -Xmx256m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
        -config test.cfg "$model.tla" >"$1.log" 2>&1 || status=$?
    if [ "$1" = "$model" ]; then
        [ "$status" = 0 ] || { tail -25 "$1.log"; exit 1; }
        grep 'distinct states found' "$1.log"
    else
        [ "$status" != 0 ] && grep -Fq "Invariant $2 is violated" "$1.log" ||
            { tail -25 "$1.log"; exit 1; }
        echo "$1 violated $2 as expected"
        grep '^State ' "$1.log"
    fi
}
model=Vsock
check Vsock
check TrustLength Contained
check RepostEarly Exclusive
check UsePeerAddress Bounded
model=Retire
check Retire
check FreeOnDeath Quarantine
check FreeOnTimeout Quarantine
check SkipScrub Erased
check ReusePort Fresh
model=Session
check Session
check MintCredit NoRefund
check ForgetReply AtMostOnce
check SkipBatch NoGap
check AllowStale Fresh
