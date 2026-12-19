#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/recovery/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp recovery/model/Reserve.* "$out/"
cd "$out"
for mode in Reserve pooled alias retry; do
  case "$mode" in
    Reserve) ;;
    pooled) sed 's/Split = TRUE/Split = FALSE/;s/ Backed Shares//' Reserve.cfg >pooled.cfg ;;
    alias) sed 's/PerSlot = FALSE/PerSlot = TRUE/;s/ Backed Shares//' Reserve.cfg >alias.cfg ;;
    retry) sed 's/Retry = FALSE/Retry = TRUE/' Reserve.cfg >retry.cfg ;;
  esac
  status=0
  "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
    -config "$mode.cfg" Reserve.tla >"$mode.log" 2>&1 || status=$?
  if [ "$mode" = Reserve ]; then
    [ "$status" = 0 ] || { tail -32 "$mode.log"; exit 1; }
    grep 'distinct states found' "$mode.log"
  else
    invariant=Protected
    if [ "$mode" = retry ]; then invariant=Shares; fi
    [ "$status" != 0 ] && grep "Invariant $invariant is violated" "$mode.log" || exit 1
    grep '^State ' "$mode.log"
  fi
done
