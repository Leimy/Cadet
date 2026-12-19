#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$PWD/build/mux/model
java=${JAVA:-$PWD/build/caps/tools/jre/Contents/Home/bin/java}
jar=${TLA_JAR:-$PWD/build/caps/tools/tla2tools.jar}
mkdir -p "$out"
cp mux/model/Cleanup.* "$out/"
cd "$out"
sed 's/ResetMux = FALSE/ResetMux = TRUE/' Cleanup.cfg >reset.cfg
sed 's/BillB = FALSE/BillB = TRUE/' Cleanup.cfg >billing.cfg
for run in Cleanup reset billing; do
  status=0
  "$java" -Xmx512m -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -cleanup \
    -config "$run.cfg" Cleanup.tla >"$run.log" 2>&1 || status=$?
  case "$run" in
    Cleanup)
      [ "$status" = 0 ] || { tail -32 "$run.log"; exit 1; }
      grep 'distinct states found' "$run.log"
      continue ;;
    reset) invariant=Retained ;;
    billing) invariant=Independent ;;
  esac
  [ "$status" != 0 ] && grep "Invariant $invariant is violated" "$run.log" || exit 1
  grep '^State ' "$run.log"
done
