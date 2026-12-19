#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/coalesce/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp coalesce/model/Coalesce.* coalesce/model/Helping.* "$out/"
cd "$out"
check() {
  model=$1 mode=$2 expected=$3
  if [ "$mode" != "$model" ]; then
    sed "s/$mode = FALSE/$mode = TRUE/" "$model.cfg" >"$mode.cfg"
  fi
  status=0
  "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
    -config "$mode.cfg" "$model.tla" >"$mode.log" 2>&1 || status=$?
  if [ "$mode" = "$model" ]; then
    [ "$status" = 0 ] || { tail -32 "$mode.log"; exit 1; }
    grep 'distinct states found' "$mode.log" | tail -1
  else
    if [ "$status" = 0 ] || ! grep -Fq "$expected" "$mode.log"; then
      tail -32 "$mode.log"
      exit 1
    fi
    echo "Enabling $mode produced $expected"
    grep '^State ' "$mode.log"
  fi
}
check Coalesce Coalesce ''
check Coalesce NoCAS 'Invariant NoResurrection is violated'
check Coalesce SplitCommit 'Invariant Fresh is violated'
check Coalesce AlwaysRing 'Invariant OneNotice is violated'
check Coalesce LoseWake 'Invariant Covered is violated'
check Helping Helping ''
check Helping Exclusive 'Temporal property Progress was violated'
check Helping DoubleDrain 'Invariant Once is violated'
check Helping StopOnEmpty 'Invariant LiveTimer is violated'
check Helping RequireSingle 'Invariant OneWrite is violated'
