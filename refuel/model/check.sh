#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/refuel/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp refuel/model/Sponsor.* "$out/"
cd "$out"
for mode in Sponsor CheckOwner CheckTicket PreservePC; do
  case "$mode" in
    Sponsor) invariant= ;;
    CheckOwner) invariant=Exclusive ;;
    CheckTicket) invariant=Current ;;
    PreservePC) invariant=Continuous ;;
  esac
  if [ "$mode" != Sponsor ]; then
    sed "s/$mode = TRUE/$mode = FALSE/" Sponsor.cfg >"$mode.cfg"
  fi
  status=0
  "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
    -config "$mode.cfg" Sponsor.tla >"$mode.log" 2>&1 || status=$?
  if [ "$mode" = Sponsor ]; then
    [ "$status" = 0 ] || { tail -32 "$mode.log"; exit 1; }
    grep 'distinct states found' "$mode.log" | tail -1
  else
    if [ "$status" = 0 ] || ! grep -q "Invariant $invariant is violated" "$mode.log"; then
      tail -32 "$mode.log"
      exit 1
    fi
    echo "Disabling $mode violated $invariant"
    grep '^State ' "$mode.log"
  fi
done
