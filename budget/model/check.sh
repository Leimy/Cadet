#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/budget/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp budget/model/Recall.* "$out/"
cd "$out"
for mode in Recall early stale twice; do
  case "$mode" in
    Recall) ;;
    early) sed 's/WaitForStop = TRUE/WaitForStop = FALSE/' Recall.cfg >early.cfg ;;
    stale) sed 's/CheckEpoch = TRUE/CheckEpoch = FALSE/' Recall.cfg >stale.cfg ;;
    twice) sed 's/AllowReplay = FALSE/AllowReplay = TRUE/' Recall.cfg >twice.cfg ;;
  esac
  status=0
  "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
    -config "$mode.cfg" Recall.tla >"$mode.log" 2>&1 || status=$?
  if [ "$mode" = Recall ]; then
    [ "$status" = 0 ] || { tail -32 "$mode.log"; exit 1; }
    grep 'distinct states found' "$mode.log" | tail -1
  else
    invariant=Stopped
    if [ "$mode" = twice ]; then invariant=Conserved; fi
    if [ "$status" = 0 ] || ! grep -q "Invariant $invariant is violated" "$mode.log"; then
      tail -32 "$mode.log"
      exit 1
    fi
    echo "$mode detected by $invariant"
    grep '^State ' "$mode.log"
  fi
done
