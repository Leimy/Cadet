#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/relay/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp relay/model/Relay.* "$out/"
cd "$out"
for mode in Relay FollowPayer BillWaiting AllowLate; do
  case "$mode" in
    Relay) invariant= ;;
    FollowPayer) invariant=Routing ;;
    BillWaiting) invariant=NoWaitCharge ;;
    AllowLate) invariant=Once ;;
  esac
  if [ "$mode" != Relay ]; then
    sed "s/$mode = FALSE/$mode = TRUE/" Relay.cfg >"$mode.cfg"
  fi
  status=0
  "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
    -config "$mode.cfg" Relay.tla >"$mode.log" 2>&1 || status=$?
  if [ "$mode" = Relay ]; then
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
