#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/caps/model
mkdir -p "$out"
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
cp caps/model/Boot.* "$out/"
cd "$out"
for run in Boot CheckEpoch CheckTicket; do
  if [ "$run" != Boot ]; then
    sed "s/$run = TRUE/$run = FALSE/" Boot.cfg > "$run.cfg"
  fi
  status=0
  "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
    -config "$run.cfg" Boot.tla >"$run.log" 2>&1 || status=$?
  if [ "$run" = Boot ]; then
    [ "$status" = 0 ] || { tail -40 "$run.log"; exit 1; }
    grep 'distinct states found' "$run.log"
  else
    [ "$status" != 0 ] && grep -q 'Invariant NoLateInstall is violated' "$run.log" || { tail -40 "$run.log"; exit 1; }
    case "$run" in
      CheckEpoch) grep -q 'failure = "revoked during delivery"' "$run.log" ;;
      CheckTicket) grep -q 'failure = "wrong call"' "$run.log" ;;
    esac
    echo "$run disabled, expected counterexample"
    grep -E '^State |failure = "[^n]' "$run.log"
  fi
done
