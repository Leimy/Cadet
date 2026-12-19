#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/delivery/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp delivery/model/Delivery.* "$out/"
cd "$out"
for mode in Delivery Unsupervised Replay LateReply StaleOffer; do
  case "$mode" in
    Delivery) failure= ;;
    Unsupervised)
      sed 's/SPECIFICATION Supervised/SPECIFICATION Spec/' Delivery.cfg >"$mode.cfg"
      failure='Temporal propert.*violated' ;;
    Replay) failure='Invariant NoReplay is violated' ;;
    LateReply) failure='Invariant Once is violated' ;;
    StaleOffer) failure='Invariant Fresh is violated' ;;
  esac
  case "$mode" in
    Replay|LateReply|StaleOffer)
      sed "s/$mode = FALSE/$mode = TRUE/" Delivery.cfg >"$mode.cfg" ;;
  esac
  status=0
  "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
    -config "$mode.cfg" Delivery.tla >"$mode.log" 2>&1 || status=$?
  if [ "$mode" = Delivery ]; then
    [ "$status" = 0 ] || { tail -32 "$mode.log"; exit 1; }
    grep 'distinct states found' "$mode.log" | tail -1
  else
    if [ "$status" = 0 ] || ! grep -q "$failure" "$mode.log"; then
      tail -32 "$mode.log"
      exit 1
    fi
    echo "$mode raised the expected failure ($failure)"
    grep '^State ' "$mode.log"
  fi
done
