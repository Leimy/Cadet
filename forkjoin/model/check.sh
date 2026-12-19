#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/forkjoin/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp forkjoin/model/ForkJoin.* "$out/"
cd "$out"
for mode in ForkJoin DoubleRefund LateFinish LateSpend EarlyJoin; do
  case "$mode" in
    ForkJoin) invariant= ;;
    DoubleRefund) invariant=Conserved ;;
    LateFinish) invariant=Once ;;
    LateSpend) invariant=Frozen ;;
    EarlyJoin) invariant=AllResults ;;
  esac
  if [ "$mode" != ForkJoin ]; then
    sed "s/$mode = FALSE/$mode = TRUE/" ForkJoin.cfg >"$mode.cfg"
  fi
  status=0
  "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
    -config "$mode.cfg" ForkJoin.tla >"$mode.log" 2>&1 || status=$?
  if [ "$mode" = ForkJoin ]; then
    [ "$status" = 0 ] || { tail -32 "$mode.log"; exit 1; }
    grep 'distinct states found' "$mode.log" | tail -1
  else
    if [ "$status" = 0 ] || ! grep -q "Invariant $invariant is violated" "$mode.log"; then
      tail -32 "$mode.log"
      exit 1
    fi
    echo "Enabling $mode violated $invariant"
    grep '^State ' "$mode.log"
  fi
done
